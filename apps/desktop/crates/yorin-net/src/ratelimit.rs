//! Rate limits as keiyoushi's `rateLimit(permits, period)` / `rateLimit(interval)` and the iOS `RateLimiter`:
//! at most `permits` requests in any `period`, and at least `interval` between two requests.

use std::{collections::VecDeque, time::Duration};

use tokio::{sync::Mutex, time::Instant};

#[derive(Debug, Clone, Copy, PartialEq, Eq, serde::Deserialize, serde::Serialize)]
#[serde(rename_all = "camelCase")]
pub struct RateLimitRule {
    pub permits: u32,
    pub period_ms: u64,
    #[serde(default)]
    pub interval_ms: u64,
}

#[derive(Debug)]
pub struct RateLimiter {
    rule: RateLimitRule,
    sent: Mutex<VecDeque<Instant>>,
}

impl RateLimiter {
    pub fn new(rule: RateLimitRule) -> Self {
        Self {
            rule,
            sent: Mutex::new(VecDeque::new()),
        }
    }

    pub fn rule(&self) -> RateLimitRule {
        self.rule
    }

    /// Waits until a request may go out, then records it. Callers queue fairly on the mutex.
    pub async fn acquire(&self) {
        let mut sent = self.sent.lock().await;
        let period = Duration::from_millis(self.rule.period_ms);
        let interval = Duration::from_millis(self.rule.interval_ms);
        let permits = self.rule.permits.max(1) as usize;
        loop {
            let now = Instant::now();
            while sent.front().is_some_and(|t| now.duration_since(*t) >= period) {
                sent.pop_front();
            }
            let mut wait = Duration::ZERO;
            if sent.len() >= permits {
                if let Some(first) = sent.front() {
                    wait = wait.max(period.saturating_sub(now.duration_since(*first)));
                }
            }
            if let Some(last) = sent.back() {
                wait = wait.max(interval.saturating_sub(now.duration_since(*last)));
            }
            if wait.is_zero() {
                sent.push_back(now);
                return;
            }
            tokio::time::sleep(wait).await;
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[tokio::test(start_paused = true)]
    async fn permits_per_period() {
        let limiter = RateLimiter::new(RateLimitRule {
            permits: 2,
            period_ms: 1000,
            interval_ms: 0,
        });
        let start = Instant::now();
        for _ in 0..5 {
            limiter.acquire().await;
        }
        // 2 at t=0, 2 at t=1s, 1 at t=2s.
        assert_eq!(start.elapsed().as_millis() / 100, 20);
    }

    #[tokio::test(start_paused = true)]
    async fn interval_between_requests() {
        let limiter = RateLimiter::new(RateLimitRule {
            permits: 100,
            period_ms: 1000,
            interval_ms: 300,
        });
        let start = Instant::now();
        for _ in 0..4 {
            limiter.acquire().await;
        }
        assert_eq!(start.elapsed().as_millis() / 100, 9);
    }
}
