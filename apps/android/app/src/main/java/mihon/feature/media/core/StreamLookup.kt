package mihon.feature.media.core

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.TimeoutCancellationException
import kotlinx.coroutines.async
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withTimeout
import kotlinx.coroutines.withTimeoutOrNull

/**
 * One provider a stream list asks: the title's source, a Stremio add-on, a plugin or a server. [key] names the
 * provider and the request (its answer is shared and remembered under it), [name] is what the list shows.
 */
class StreamLane(
    val key: String,
    val name: String,
    val timeoutMs: Long = StreamLanes.TIMEOUT_MS,
    val ask: suspend () -> StreamOffer,
)

/** The same lane, its answer changed by [transform] (which is remembered with it). */
fun StreamLane.map(
    transform: suspend (StreamOffer) -> StreamOffer,
) = StreamLane(key, name, timeoutMs) { transform(ask()) }

sealed interface LaneState {
    data object Loading : LaneState
    data class Done(val offer: StreamOffer) : LaneState
    data class Failed(val message: String, val timedOut: Boolean) : LaneState
}

/** A lookup as it stands: every provider's state in list order, and what the answered ones offer together. */
data class LiveOffer(val lanes: List<Pair<StreamLane, LaneState>>) {
    val offer: StreamOffer by lazy {
        lanes.fold(StreamOffer.EMPTY) { acc, (_, state) -> if (state is LaneState.Done) acc + state.offer else acc }
    }

    /** The providers still being asked. */
    val pending: List<String> get() = lanes.filter { it.second == LaneState.Loading }.map { it.first.name }

    val complete: Boolean get() = lanes.none { it.second == LaneState.Loading }
}

/** The answers every lookup shares: a provider asked twice (the picker, then Play) runs once, and is remembered. */
object StreamLanes {
    const val TIMEOUT_MS = 10_000L
    const val REMEMBER_MS = 5 * 60_000L

    private class Entry(val answer: Deferred<StreamOffer>, val startedAt: Long)

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val entries = HashMap<String, Entry>()

    /** [lane]'s answer: a remembered one, the one already on its way, or a new one. Throws on failure or timeout. */
    suspend fun answer(lane: StreamLane, now: () -> Long = System::currentTimeMillis): StreamOffer {
        val entry = synchronized(entries) {
            val at = now()
            entries.values.removeAll { it.answer.isCompleted && at - it.startedAt >= REMEMBER_MS }
            entries[lane.key]?.takeUnless { it.answer.isCompleted && it.answer.isCancelled }
                ?: Entry(scope.async { lane.ask() }, at).also { entries[lane.key] = it }
        }
        return try {
            withTimeout(lane.timeoutMs) { entry.answer.await() }
        } catch (e: TimeoutCancellationException) {
            forget(lane.key, entry)
            entry.answer.cancel()
            throw LaneTimeout()
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            // Failures aren't remembered: Retry (or the next lookup) asks again.
            forget(lane.key, entry)
            throw e
        }
    }

    private fun forget(key: String, entry: Entry) = synchronized(entries) {
        if (entries[key] === entry) entries.remove(key)
    }

    /** Forgets everything (tests). */
    fun clear() = synchronized(entries) { entries.clear() }

    class LaneTimeout : Exception("Timed out")
}

/**
 * Asks every lane at once and publishes each answer as it comes ([state]); a lane that fails or times out can be
 * asked again with [retry].
 */
class StreamLookup(
    private val lanes: List<StreamLane>,
    private val scope: CoroutineScope,
    private val describe: (Exception) -> String = { it.message ?: it::class.simpleName.orEmpty() },
) {
    private val _state = MutableStateFlow(LiveOffer(lanes.map { it to LaneState.Loading }))
    val state: StateFlow<LiveOffer> = _state.asStateFlow()
    private val jobs = HashMap<String, Job>()

    init {
        lanes.forEach(::start)
    }

    fun retry(key: String) {
        lanes.firstOrNull { it.key == key }?.let(::start)
    }

    fun cancel() = jobs.values.forEach(Job::cancel)

    private fun start(lane: StreamLane) {
        jobs[lane.key]?.cancel()
        set(lane, LaneState.Loading)
        jobs[lane.key] = scope.launch {
            val state = try {
                LaneState.Done(StreamLanes.answer(lane))
            } catch (e: StreamLanes.LaneTimeout) {
                LaneState.Failed(describe(e), timedOut = true)
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                LaneState.Failed(describe(e), timedOut = false)
            }
            set(lane, state)
        }
    }

    private fun set(lane: StreamLane, state: LaneState) = _state.update { live ->
        LiveOffer(live.lanes.map { if (it.first.key == lane.key) lane to state else it })
    }

    /** Waits for every lane. */
    suspend fun all(): StreamOffer = state.first { it.complete }.offer

    /**
     * Waits until a lane answered with a stream [matches] takes (that provider has given all it has), or every lane
     * answered: what "Continue with last source" plays from.
     */
    suspend fun answeredWith(matches: (MediaStream) -> Boolean): StreamOffer = state.first { live ->
        live.complete ||
            live.lanes.any { (_, s) -> s is LaneState.Done && s.offer.streams.any(matches) }
    }.offer

    /**
     * What Play starts with: once something playable answered, it waits [graceMs] more (or until [preferred] lanes
     * answered) for better streams, then returns what there is; otherwise it waits for every lane.
     */
    suspend fun best(graceMs: Long = BEST_GRACE_MS, preferred: (StreamLane) -> Boolean = { false }): StreamOffer {
        val first = state.first { live -> live.complete || live.offer.streams.isNotEmpty() }
        if (first.complete) return first.offer
        val waitsFor = lanes.any(preferred)
        withTimeoutOrNull(graceMs) {
            state.first { live ->
                live.complete ||
                    (waitsFor && live.lanes.none { (lane, s) -> preferred(lane) && s == LaneState.Loading })
            }
        }
        return state.value.offer
    }

    companion object {
        const val BEST_GRACE_MS = 1_500L

        /** A lookup that only waits ([best], [all]): its own scope, cancelled with the caller. */
        suspend fun <T> run(lanes: List<StreamLane>, block: suspend (StreamLookup) -> T): T {
            val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
            return try {
                block(StreamLookup(lanes, scope))
            } finally {
                scope.coroutineContext[Job]?.cancel()
            }
        }
    }
}

/** A step several lanes need first (a title's TMDB id, its anime ids): the first lane runs it, the others wait for it. */
class SharedStep<T>(private val block: suspend () -> T) {
    private val mutex = Mutex()
    private var done: Pair<T, Unit>? = null

    suspend fun get(): T = mutex.withLock {
        done?.let { return@withLock it.first }
        block().also { done = it to Unit }
    }
}
