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
    /// The closed beta: the account is waiting for approval (HTTP 403 `beta_waitlist`). Not an error to show:
    /// the app shows the waitlist and an invite-code field, and stops syncing until it's approved.
    #[error("This account is on the Yorin beta waitlist")]
    Waitlist,
    /// The account was refused for the beta (HTTP 403 `beta_blocked`).
    #[error("Sync isn't available for this account")]
    Blocked,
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
