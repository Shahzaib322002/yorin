package mihon.feature.media.tracking

import io.kotest.matchers.shouldBe
import org.junit.jupiter.api.Test

class TrackingRetryQueueTest {

    @Test
    fun `backoff doubles from 30 seconds and caps at 6 hours`() {
        TrackingRetryQueue.backoff(0) shouldBe 30_000
        TrackingRetryQueue.backoff(1) shouldBe 60_000
        TrackingRetryQueue.backoff(3) shouldBe 240_000
        TrackingRetryQueue.backoff(40) shouldBe 6 * 60 * 60 * 1000L
    }

    @Test
    fun `entries coalesce and a new change resets the backoff`() {
        var items = TrackingRetryQueue.enqueue(emptyList(), 1, 2, now = 0)
        items = TrackingRetryQueue.failed(items, items.single(), now = 30_000).items
        items.single().attempts shouldBe 1
        items = TrackingRetryQueue.enqueue(items, 1, 2, now = 40_000)
        items.single() shouldBe RetryItem(1, 2, attempts = 0, nextAt = 70_000)
        items = TrackingRetryQueue.enqueue(items, 1, 3, now = 40_000)
        items.size shouldBe 2
    }

    @Test
    fun `only due items run and the next wake is the earliest`() {
        val items = listOf(RetryItem(1, 2, nextAt = 100), RetryItem(1, 3, nextAt = 50))
        TrackingRetryQueue.due(items, now = 60).map { it.trackerId } shouldBe listOf(3L)
        TrackingRetryQueue.nextWake(items) shouldBe 50
        TrackingRetryQueue.nextWake(emptyList()) shouldBe null
    }

    @Test
    fun `gives up after the last attempt`() {
        val item = RetryItem(1, 2, attempts = TrackingRetryQueue.MAX_ATTEMPTS - 1)
        val failure = TrackingRetryQueue.failed(listOf(item), item, now = 0)
        failure.exhausted shouldBe true
        failure.items shouldBe emptyList()
    }
}
