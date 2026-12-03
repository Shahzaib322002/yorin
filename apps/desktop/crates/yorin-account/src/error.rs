#[derive(Debug, thiserror::Error, Clone, PartialEq)]
pub enum AccountError {
    /// Offline, DNS, a timeout or a 5xx: worth retrying later.
    #[error("{0}")]
    Network(String),
    /// The session is gone (refresh refused, 401): the user has to sign in again.
    #[error("You were signed out. Sign in again.")]
    SignedOut,
    #[error("You aren't signed in")]
    NotSignedIn,
    /// The server refused the request.
    #[error("{message}")]
    Api { status: u16, message: String },
    /// A QR login or sign-in that took too long.
    #[error("{0}")]
    Expired(String),
    #[error("database: {0}")]
    Db(String),
    #[error("{0}")]
    Invalid(String),
}

impl AccountError {
    /// Failures a later sync may get past (the app keeps the error for the status line and tries again).
    pub fn is_transient(&self) -> bool {
        matches!(self, AccountError::Network(_))
    }
}

impl From<yorin_db::rusqlite::Error> for AccountError {
    fn from(e: yorin_db::rusqlite::Error) -> Self {
        AccountError::Db(e.to_string())
    }
}

impl From<serde_json::Error> for AccountError {
    fn from(e: serde_json::Error) -> Self {
        AccountError::Invalid(e.to_string())
    }
}
