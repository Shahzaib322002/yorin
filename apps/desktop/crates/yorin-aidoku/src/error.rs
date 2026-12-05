use yorin_net::NetError;

/// Errors from running a source's WebAssembly (iOS `AixError`).
#[derive(Debug, Clone, thiserror::Error)]
pub enum AixError {
    /// The source returned an error message.
    #[error("{0}")]
    Message(String),
    /// The source returned one of aidoku-rs's error codes.
    #[error("The source failed in {function} ({})", describe(*.code))]
    Code { code: i32, function: String },
    /// The source panicked or trapped.
    #[error("The source crashed: {0}")]
    Aborted(String),
    /// The module needs something this host cannot give it.
    #[error("Not supported for Aidoku sources: {0}")]
    Unsupported(String),
    #[error("The source returned something unreadable: {0}")]
    InvalidResult(String),
    /// A request a host function made failed (kept so a Cloudflare check reaches the UI).
    #[error("{0}")]
    Net(NetError),
    #[error("{0}")]
    Package(String),
}

/// `AidokuError::error_code`.
fn describe(code: i32) -> String {
    match code {
        -1 => "invalid input".into(),
        -2 => "not implemented".into(),
        -3 => "network error".into(),
        -4 => "HTML error".into(),
        -5 => "JavaScript error".into(),
        -6 => "image error".into(),
        -7 => "text encoding error".into(),
        -8 => "JSON error".into(),
        -9 => "unreadable input".into(),
        other => format!("code {other}"),
    }
}

impl From<crate::postcard::Failure> for AixError {
    fn from(e: crate::postcard::Failure) -> Self {
        AixError::InvalidResult(e.0)
    }
}
