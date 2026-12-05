package mihon.feature.jssources

import com.dokar.quickjs.QuickJs
import kotlinx.coroutines.Dispatchers

/**
 * Loads quickjs-kt's native library before its first use. It ships renamed to libqjskt.so (see
 * scripts/repack-quickjs-kt.sh) because the app already has a libquickjs.so, zhanghai's quickjs-android, which
 * extensions use through `app.cash.quickjs`. JNI finds quickjs-kt's functions in any library the app loaded, so loading
 * it here is enough; quickjs-kt's own `loadLibrary("quickjs")` then just loads the other one.
 *
 * On the JVM (unit tests) there is no such library and quickjs-kt loads its desktop build instead.
 */
internal object JsNative {
    private val loaded by lazy {
        try {
            System.loadLibrary("qjskt")
        } catch (_: UnsatisfiedLinkError) {
            // Not Android
        }
    }

    /**
     * quickjs-kt counts live runtimes in one process-wide int without atomics (`cache_java_vm` /
     * `clear_java_vm_cache` in its JNI layer). Runtimes created or closed at the same time lose updates, and when the
     * count wrongly reaches zero it drops the cached JavaVM and JNI refs while runtimes still use them: their callbacks
     * fail ("Cannot get jni env because the vm is not cached.") so a script waits forever, or the process crashes.
     */
    private val lifecycle = Any()

    fun create(): QuickJs {
        loaded
        return synchronized(lifecycle) { QuickJs.create(Dispatchers.Default) }
    }

    /** Waits for the runtime's running evaluation: none of its bindings may [create] meanwhile. */
    fun close(quickJs: QuickJs) = synchronized(lifecycle) { quickJs.close() }
}
