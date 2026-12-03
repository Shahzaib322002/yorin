//! `__mediaHost.aes`: synchronous AES decryption (the iOS `MediaAES`, RustCrypto here).
//!
//! Request `{op, mode, keyHex, ivHex, dataB64, padding}` → `{"dataB64": …}` or `{"error": …}`. CBC and ECB check
//! and strip PKCS#7 unless `padding` is `"none"`; CTR increments the whole 128-bit counter big-endian
//! (`AES/CTR/NoPadding`) and never pads.

use aes::cipher::{block_padding::NoPadding, BlockDecryptMut, KeyInit, KeyIvInit, StreamCipher};
use base64::Engine as _;
use serde_json::{json, Value};

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Mode {
    Cbc,
    Ctr,
    Ecb,
}

/// Handles one bridge request and returns the reply JSON.
pub fn handle(request_json: &str) -> String {
    match run(request_json) {
        Ok(plain) => json!({ "dataB64": base64::engine::general_purpose::STANDARD.encode(plain) }).to_string(),
        Err(message) => json!({ "error": message }).to_string(),
    }
}

fn run(request_json: &str) -> Result<Vec<u8>, String> {
    let request: Value = serde_json::from_str(request_json).map_err(|e| format!("invalid request: {e}"))?;
    let text = |k: &str| request.get(k).and_then(Value::as_str).unwrap_or("");
    let op = request.get("op").and_then(Value::as_str).unwrap_or("decrypt");
    if op != "decrypt" {
        return Err("unsupported op".into());
    }
    let mode = match text("mode").to_ascii_lowercase().as_str() {
        "cbc" => Mode::Cbc,
        "ctr" => Mode::Ctr,
        "ecb" => Mode::Ecb,
        other => return Err(format!("unsupported mode {other}")),
    };
    let cleaned: String = text("dataB64")
        .chars()
        .filter(|c| c.is_ascii_alphanumeric() || matches!(c, '+' | '/' | '='))
        .collect();
    let data = base64::engine::general_purpose::STANDARD
        .decode(cleaned.trim_end_matches('='))
        .or_else(|_| base64::engine::general_purpose::STANDARD_NO_PAD.decode(cleaned.trim_end_matches('=')))
        .map_err(|_| "dataB64 is not Base64".to_string())?;
    let pkcs7 = mode != Mode::Ctr && request.get("padding").and_then(Value::as_str).unwrap_or("pkcs7") == "pkcs7";
    decrypt(mode, &hex(text("keyHex"))?, &hex(text("ivHex"))?, &data, pkcs7)
}

/// Decrypts `data`; errors read like the iOS messages.
pub fn decrypt(mode: Mode, key: &[u8], iv: &[u8], data: &[u8], pkcs7: bool) -> Result<Vec<u8>, String> {
    if ![16, 24, 32].contains(&key.len()) {
        return Err(format!(
            "bad key length {} bits (AES needs 128, 192 or 256)",
            key.len() * 8
        ));
    }
    if mode != Mode::Ecb && iv.len() != 16 {
        return Err("the IV must be 16 bytes".into());
    }
    if mode != Mode::Ctr && !data.len().is_multiple_of(16) {
        return Err("data is not a multiple of 16 bytes".into());
    }
    let mut buf = data.to_vec();
    macro_rules! block_mode {
        ($cipher:ty) => {
            match mode {
                Mode::Cbc => {
                    cbc::Decryptor::<$cipher>::new_from_slices(key, iv)
                        .map_err(|e| e.to_string())?
                        .decrypt_padded_mut::<NoPadding>(&mut buf)
                        .map_err(|_| "AES decryption failed".to_string())?;
                }
                Mode::Ecb => {
                    ecb::Decryptor::<$cipher>::new_from_slice(key)
                        .map_err(|e| e.to_string())?
                        .decrypt_padded_mut::<NoPadding>(&mut buf)
                        .map_err(|_| "AES decryption failed".to_string())?;
                }
                Mode::Ctr => {
                    ctr::Ctr128BE::<$cipher>::new_from_slices(key, iv)
                        .map_err(|e| e.to_string())?
                        .apply_keystream(&mut buf);
                }
            }
        };
    }
    match key.len() {
        16 => block_mode!(aes::Aes128),
        24 => block_mode!(aes::Aes192),
        _ => block_mode!(aes::Aes256),
    }
    if pkcs7 {
        unpad(&mut buf)?;
    }
    Ok(buf)
}

fn unpad(data: &mut Vec<u8>) -> Result<(), String> {
    let Some(&last) = data.last() else {
        return Err("bad padding".into());
    };
    let n = last as usize;
    if !(1..=16).contains(&n) || n > data.len() || !data[data.len() - n..].iter().all(|&b| b == last) {
        return Err("bad padding".into());
    }
    data.truncate(data.len() - n);
    Ok(())
}

fn hex(text: &str) -> Result<Vec<u8>, String> {
    if !text.len().is_multiple_of(2) {
        return Err("not a hex string".into());
    }
    (0..text.len())
        .step_by(2)
        .map(|i| u8::from_str_radix(&text[i..i + 2], 16).map_err(|_| "not a hex string".to_string()))
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    // NIST SP 800-38A F.2.1 (CBC-AES128) and F.5.1 (CTR-AES128), first block.
    const KEY: &str = "2b7e151628aed2a6abf7158809cf4f3c";
    const PLAIN: &str = "6bc1bee22e409f96e93d7e117393172a";

    fn b64(hex_text: &str) -> String {
        base64::engine::general_purpose::STANDARD.encode(hex(hex_text).unwrap())
    }

    fn reply(json: String) -> Value {
        serde_json::from_str(&json).unwrap()
    }

    #[test]
    fn cbc_without_padding_matches_nist() {
        let r = reply(handle(
            &json!({"mode":"cbc","keyHex":KEY,"ivHex":"000102030405060708090a0b0c0d0e0f","dataB64":b64("7649abac8119b246cee98e9b12e9197d"),"padding":"none"}).to_string(),
        ));
        assert_eq!(r["dataB64"], b64(PLAIN));
    }

    #[test]
    fn ctr_matches_nist() {
        let r = reply(handle(
            &json!({"mode":"ctr","keyHex":KEY,"ivHex":"f0f1f2f3f4f5f6f7f8f9fafbfcfdfeff","dataB64":b64("874d6191b620e3261bef6864990db6ce")}).to_string(),
        ));
        assert_eq!(r["dataB64"], b64(PLAIN));
    }

    #[test]
    fn ecb_and_pkcs7() {
        // ECB-AES128 of PLAIN (F.1.1), then a full padding block is not present → bad padding.
        let r = reply(handle(
            &json!({"mode":"ecb","keyHex":KEY,"ivHex":"","dataB64":b64("3ad77bb40d7a3660a89ecaf32466ef97"),"padding":"none"}).to_string(),
        ));
        assert_eq!(r["dataB64"], b64(PLAIN));
        let r = reply(handle(
            &json!({"mode":"ecb","keyHex":KEY,"ivHex":"","dataB64":b64("3ad77bb40d7a3660a89ecaf32466ef97")})
                .to_string(),
        ));
        assert_eq!(r["error"], "bad padding");
    }

    #[test]
    fn errors_are_reported() {
        let r = reply(handle(
            &json!({"mode":"cbc","keyHex":"00","ivHex":"","dataB64":""}).to_string(),
        ));
        assert!(r["error"].as_str().unwrap().contains("bad key length"));
        let r = reply(handle(&json!({"mode":"gcm"}).to_string()));
        assert!(r["error"].as_str().unwrap().contains("unsupported mode"));
    }
}
