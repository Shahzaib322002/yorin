//! Which Yorin account backend to talk to. Nothing is built in: the app's build passes the Supabase project's URL
//! and publishable (anon) key at compile time (`YORIN_ACCOUNT_URL` / `YORIN_ACCOUNT_KEY`, see the desktop README,
//! "Yorin account backend"). Without them the account feature stays off. The key is public by design (every table
//! is behind row-level security); never use a service-role key.

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Project {
    pub url: &'static str,
    pub key: &'static str,
}

impl Project {
    /// The project from the build's values; `None` while either is missing or empty.
    pub fn from_build(url: Option<&'static str>, key: Option<&'static str>) -> Option<Project> {
        let url = url.map(str::trim).filter(|s| !s.is_empty())?;
        let key = key.map(str::trim).filter(|s| !s.is_empty())?;
        Some(Project { url, key })
    }
}

/// Where the provider sends the browser back after sign-in.
pub const REDIRECT: &str = "yorin://auth-callback";

/// The QR login link a signed-in phone (or this app) opens to approve a device.
pub const LOGIN_LINK: &str = "yorin://login";

#[cfg(test)]
mod tests {
    use super::Project;

    #[test]
    fn missing_or_empty_values_mean_no_backend() {
        assert_eq!(Project::from_build(None, Some("k")), None);
        assert_eq!(Project::from_build(Some("https://x.supabase.co"), Some(" ")), None);
        assert_eq!(
            Project::from_build(Some("https://x.supabase.co"), Some("k")),
            Some(Project {
                url: "https://x.supabase.co",
                key: "k"
            })
        );
    }
}
