//! Optional Yorin accounts for the desktop (docs/ACCOUNTS_PLAN.md), following the client contract in
//! `contracts/fixtures/sync/README.md`:
//!
//! - [`auth`]: sign in with Google or Discord (PKCE through the system browser, `yorin://auth-callback`), refresh,
//!   sign out; [`qr`]: "Sign in with your phone" (this computer as the new device) and approving another device.
//! - [`profile`]: profile, devices, delete account; [`social`]: friends, recommendations, the activity feed.
//! - [`sync`]: the library, progress and categories rows (keys in [`keys`], merge rule in [`merge`]), mapped to and
//!   from the local database ([`store`]), pushed and pulled with a cursor ([`engine`]).
//!
//! Every request goes through the [`http::Http`] trait: the app implements it over `yorin-net`, tests script it.
//! Tokens are the caller's to keep (the OS keyring); nothing here writes them anywhere.

pub mod auth;
pub mod beta;
pub mod client;
pub mod config;
pub mod engine;
pub mod error;
pub mod http;
pub mod keys;
pub mod merge;
pub mod profile;
pub mod qr;
pub mod social;
pub mod store;
pub mod time;

pub use client::Client;
pub use error::AccountError;

pub type Result<T> = std::result::Result<T, AccountError>;
