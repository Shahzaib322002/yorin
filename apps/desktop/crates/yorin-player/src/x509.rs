//! Just enough DER to tell which root certificates the Windows libmpv's mbedtls can load.
//!
//! FFmpeg's mbedtls backend fails every https connection when `mbedtls_x509_crt_parse_file` returns anything but 0,
//! and that call returns the number of certificates it could not parse. One odd root in the Windows store (an
//! Ed25519 or brainpool key, an RSA-PSS signature, a critical extension mbedtls has no parser for) therefore broke all
//! https playback. `ca_file` keeps only what passes `mbedtls_accepts`; anything this reader doesn't understand is left
//! out rather than risked.

/// A DER element: its tag byte and its contents.
struct Tlv<'a> {
    tag: u8,
    body: &'a [u8],
}

/// Reads one element from the front of `input`, returning it and what follows.
fn read(input: &[u8]) -> Option<(Tlv<'_>, &[u8])> {
    let (&tag, rest) = input.split_first()?;
    if tag & 0x1f == 0x1f {
        return None; // multi-byte tags never appear in the fields read here
    }
    let (&first, rest) = rest.split_first()?;
    let (len, rest) = if first < 0x80 {
        (first as usize, rest)
    } else {
        let n = (first & 0x7f) as usize;
        if n == 0 || n > 4 || rest.len() < n {
            return None;
        }
        let len = rest[..n].iter().fold(0usize, |acc, b| acc << 8 | *b as usize);
        (len, &rest[n..])
    };
    let (body, rest) = rest.split_at_checked(len)?;
    Some((Tlv { tag, body }, rest))
}

/// Reads an element that must have `tag`.
fn expect(input: &[u8], tag: u8) -> Option<(&[u8], &[u8])> {
    let (t, rest) = read(input)?;
    (t.tag == tag).then_some((t.body, rest))
}

const SEQUENCE: u8 = 0x30;
const SET: u8 = 0x31;
const OID: u8 = 0x06;
const BOOLEAN: u8 = 0x01;
const OCTET_STRING: u8 = 0x04;

// Object identifiers, DER-encoded contents.
const RSA: &[u8] = &[0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 0x01, 0x01, 0x01];
const EC_PUBLIC_KEY: &[u8] = &[0x2a, 0x86, 0x48, 0xce, 0x3d, 0x02, 0x01];
const CURVES: &[&[u8]] = &[
    &[0x2a, 0x86, 0x48, 0xce, 0x3d, 0x03, 0x01, 0x07], // P-256
    &[0x2b, 0x81, 0x04, 0x00, 0x22],                   // P-384
    &[0x2b, 0x81, 0x04, 0x00, 0x23],                   // P-521
];
const SIGNATURES: &[&[u8]] = &[
    &[0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 0x01, 0x01, 0x05], // sha1WithRSAEncryption
    &[0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 0x01, 0x01, 0x0b], // sha256WithRSAEncryption
    &[0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 0x01, 0x01, 0x0c], // sha384WithRSAEncryption
    &[0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 0x01, 0x01, 0x0d], // sha512WithRSAEncryption
    &[0x2a, 0x86, 0x48, 0xce, 0x3d, 0x04, 0x01],             // ecdsa-with-SHA1
    &[0x2a, 0x86, 0x48, 0xce, 0x3d, 0x04, 0x03, 0x02],       // ecdsa-with-SHA256
    &[0x2a, 0x86, 0x48, 0xce, 0x3d, 0x04, 0x03, 0x03],       // ecdsa-with-SHA384
    &[0x2a, 0x86, 0x48, 0xce, 0x3d, 0x04, 0x03, 0x04],       // ecdsa-with-SHA512
];
/// Extensions mbedtls parses and can therefore accept as critical: basic constraints, key usage, extended key
/// usage, subject alternative name.
const CRITICAL_OK: &[&[u8]] = &[
    &[0x55, 0x1d, 0x13],
    &[0x55, 0x1d, 0x0f],
    &[0x55, 0x1d, 0x25],
    &[0x55, 0x1d, 0x11],
];
const COMMON_NAME: &[u8] = &[0x55, 0x04, 0x03];

/// The fields of a certificate this module looks at.
struct Cert<'a> {
    subject: &'a [u8],
    key_alg: &'a [u8],
    key_params: &'a [u8],
    extensions: Option<&'a [u8]>,
    signature: &'a [u8],
}

fn parse(der: &[u8]) -> Option<Cert<'_>> {
    let (cert, rest) = expect(der, SEQUENCE)?;
    if !rest.is_empty() {
        return None;
    }
    let (tbs, after_tbs) = expect(cert, SEQUENCE)?;
    let (sig_alg, _) = expect(after_tbs, SEQUENCE)?;
    let (signature, _) = expect(sig_alg, OID)?;

    let mut p = tbs;
    if let Some((t, rest)) = read(p) {
        if t.tag == 0xa0 {
            p = rest; // [0] version
        }
    }
    let (_serial, p) = read(p)?;
    let (_inner_sig, p) = expect(p, SEQUENCE)?;
    let (_issuer, p) = expect(p, SEQUENCE)?;
    let (_validity, p) = expect(p, SEQUENCE)?;
    let (subject, p) = expect(p, SEQUENCE)?;
    let (spki, mut p) = expect(p, SEQUENCE)?;
    let (alg, _) = expect(spki, SEQUENCE)?;
    let (key_alg, key_params) = expect(alg, OID)?;

    let mut extensions = None;
    while !p.is_empty() {
        let (t, rest) = read(p)?;
        if t.tag == 0xa3 {
            extensions = Some(expect(t.body, SEQUENCE)?.0);
        }
        p = rest;
    }
    Some(Cert {
        subject,
        key_alg,
        key_params,
        extensions,
        signature,
    })
}

fn key_ok(c: &Cert) -> bool {
    if c.key_alg == RSA {
        return true;
    }
    c.key_alg == EC_PUBLIC_KEY && expect(c.key_params, OID).is_some_and(|(curve, _)| CURVES.contains(&curve))
}

fn extensions_ok(c: &Cert) -> bool {
    let Some(mut p) = c.extensions else {
        return true;
    };
    let mut seen: Vec<&[u8]> = Vec::new();
    while !p.is_empty() {
        let Some((ext, rest)) = expect(p, SEQUENCE) else {
            return false;
        };
        p = rest;
        let Some((oid, after)) = expect(ext, OID) else {
            return false;
        };
        // mbedtls refuses a certificate that repeats an extension.
        if seen.contains(&oid) {
            return false;
        }
        seen.push(oid);
        let critical = matches!(expect(after, BOOLEAN), Some((b, _)) if b.first().is_some_and(|v| *v != 0));
        if critical && !CRITICAL_OK.contains(&oid) {
            return false;
        }
        let value = match expect(after, BOOLEAN) {
            Some((_, rest)) => rest,
            None => after,
        };
        if expect(value, OCTET_STRING).is_none() {
            return false;
        }
    }
    true
}

/// Whether mbedtls will load this certificate (DER). Errs towards no.
pub(crate) fn mbedtls_accepts(der: &[u8]) -> bool {
    parse(der).is_some_and(|c| key_ok(&c) && SIGNATURES.contains(&c.signature) && extensions_ok(&c))
}

/// The subject's common name, for the log line that names the roots left out.
pub(crate) fn common_name(der: &[u8]) -> Option<String> {
    let c = parse(der)?;
    let mut sets = c.subject;
    while !sets.is_empty() {
        let (set, rest) = expect(sets, SET)?;
        sets = rest;
        let mut atvs = set;
        while !atvs.is_empty() {
            let (atv, rest) = expect(atvs, SEQUENCE)?;
            atvs = rest;
            let (oid, value) = expect(atv, OID)?;
            if oid == COMMON_NAME {
                let (v, _) = read(value)?;
                return Some(String::from_utf8_lossy(v.body).into_owned());
            }
        }
    }
    None
}

#[cfg(test)]
mod tests {
    use super::*;

    fn tlv(tag: u8, body: &[u8]) -> Vec<u8> {
        let mut out = vec![tag];
        match body.len() {
            n if n < 0x80 => out.push(n as u8),
            n if n < 0x100 => out.extend([0x81, n as u8]),
            n => out.extend([0x82, (n >> 8) as u8, n as u8]),
        }
        out.extend_from_slice(body);
        out
    }

    fn seq(parts: &[Vec<u8>]) -> Vec<u8> {
        tlv(SEQUENCE, &parts.concat())
    }

    fn oid(o: &[u8]) -> Vec<u8> {
        tlv(OID, o)
    }

    fn ext(o: &[u8], critical: bool) -> Vec<u8> {
        let mut parts = vec![oid(o)];
        if critical {
            parts.push(tlv(BOOLEAN, &[0xff]));
        }
        parts.push(tlv(OCTET_STRING, &tlv(SEQUENCE, &[])));
        seq(&parts)
    }

    const ED25519: &[u8] = &[0x2b, 0x65, 0x70];
    const BRAINPOOL_P256: &[u8] = &[0x2b, 0x24, 0x03, 0x03, 0x02, 0x08, 0x01, 0x01, 0x07];
    const NAME_CONSTRAINTS: &[u8] = &[0x55, 0x1d, 0x1e];
    const RSA_PSS: &[u8] = &[0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 0x01, 0x01, 0x0a];

    /// A self-signed-looking certificate with the given key algorithm (+ parameters), signature and extensions.
    fn cert(key: &[Vec<u8>], sig: &[u8], exts: &[Vec<u8>]) -> Vec<u8> {
        let name = seq(&[tlv(SET, &seq(&[oid(COMMON_NAME), tlv(0x0c, b"Test Root")]))]);
        let mut tbs = vec![
            tlv(0xa0, &tlv(0x02, &[2])),
            tlv(0x02, &[1]),
            seq(&[oid(sig)]),
            name.clone(),
            seq(&[tlv(0x17, b"200101000000Z"), tlv(0x17, b"400101000000Z")]),
            name,
            seq(&[seq(key), tlv(0x03, &[0, 1, 2, 3])]),
        ];
        if !exts.is_empty() {
            tbs.push(tlv(0xa3, &seq(exts)));
        }
        seq(&[seq(&tbs), seq(&[oid(sig)]), tlv(0x03, &[0, 9, 9])])
    }

    const SHA256_RSA: &[u8] = SIGNATURES[1];
    const ECDSA_SHA384: &[u8] = SIGNATURES[6];
    const BASIC_CONSTRAINTS: &[u8] = CRITICAL_OK[0];
    const P384: &[u8] = CURVES[1];

    #[test]
    fn accepts_rsa_and_nist_ec_roots() {
        assert!(mbedtls_accepts(&cert(
            &[oid(RSA), tlv(0x05, &[])],
            SHA256_RSA,
            &[ext(BASIC_CONSTRAINTS, true)]
        )));
        assert!(mbedtls_accepts(&cert(
            &[oid(EC_PUBLIC_KEY), oid(P384)],
            ECDSA_SHA384,
            &[]
        )));
    }

    #[test]
    fn rejects_keys_and_signatures_mbedtls_cannot_load() {
        assert!(!mbedtls_accepts(&cert(&[oid(ED25519)], ED25519, &[])));
        assert!(!mbedtls_accepts(&cert(
            &[oid(EC_PUBLIC_KEY), oid(BRAINPOOL_P256)],
            ECDSA_SHA384,
            &[]
        )));
        assert!(!mbedtls_accepts(&cert(&[oid(RSA), tlv(0x05, &[])], RSA_PSS, &[])));
    }

    #[test]
    fn rejects_unknown_critical_and_repeated_extensions() {
        let rsa = [oid(RSA), tlv(0x05, &[])];
        assert!(!mbedtls_accepts(&cert(
            &rsa,
            SHA256_RSA,
            &[ext(NAME_CONSTRAINTS, true)]
        )));
        assert!(mbedtls_accepts(&cert(
            &rsa,
            SHA256_RSA,
            &[ext(NAME_CONSTRAINTS, false)]
        )));
        assert!(!mbedtls_accepts(&cert(
            &rsa,
            SHA256_RSA,
            &[ext(BASIC_CONSTRAINTS, true), ext(BASIC_CONSTRAINTS, false)]
        )));
    }

    #[test]
    fn rejects_garbage_and_trailing_bytes() {
        assert!(!mbedtls_accepts(&[]));
        assert!(!mbedtls_accepts(&[0x30, 0x82, 0xff]));
        let mut c = cert(&[oid(RSA), tlv(0x05, &[])], SHA256_RSA, &[]);
        c.push(0);
        assert!(!mbedtls_accepts(&c));
    }

    #[test]
    fn reads_the_common_name() {
        let c = cert(&[oid(RSA), tlv(0x05, &[])], SHA256_RSA, &[]);
        assert_eq!(common_name(&c).as_deref(), Some("Test Root"));
    }

    /// Mozilla's roots are what mbedtls is normally used with: every one of them must pass, so the filter only ever
    /// drops the unusual ones.
    #[test]
    fn keeps_every_mozilla_root() {
        let roots = webpki_root_certs::TLS_SERVER_ROOT_CERTS;
        assert!(roots.len() > 100);
        let dropped: Vec<_> = roots
            .iter()
            .filter(|c| !mbedtls_accepts(c.as_ref()))
            .map(|c| common_name(c.as_ref()).unwrap_or_default())
            .collect();
        assert!(dropped.is_empty(), "dropped: {dropped:?}");
    }
}
