package mihon.feature.media.shares

import com.hierynomus.msdtyp.AccessMask
import com.hierynomus.mserref.NtStatus
import com.hierynomus.msfscc.FileAttributes
import com.hierynomus.mssmb2.SMB2CreateDisposition
import com.hierynomus.mssmb2.SMB2ShareAccess
import com.hierynomus.mssmb2.SMBApiException
import com.hierynomus.smbj.SMBClient
import com.hierynomus.smbj.SmbConfig
import com.hierynomus.smbj.auth.AuthenticationContext
import com.hierynomus.smbj.connection.Connection
import com.hierynomus.smbj.session.Session
import com.hierynomus.smbj.share.DiskShare
import com.hierynomus.smbj.share.File
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import logcat.LogPriority
import logcat.logcat
import java.io.BufferedInputStream
import java.io.OutputStream
import java.net.InetAddress
import java.net.ServerSocket
import java.net.Socket
import java.util.EnumSet
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit

/** One SMB share account. [toString] never prints the password. */
data class SmbAccount(
    val host: String,
    val port: Int,
    val share: String,
    /** The folder inside the share the user typed (`/` for the share's root). */
    val root: String,
    val user: String,
    val password: String,
) {
    constructor(address: SmbAddress, user: String, password: String) :
        this(address.hostName, address.port ?: 445, address.share, address.path, user, password)

    /** A share path (`/Movies/A.mkv`, relative to the typed folder) as smbj's path inside the share. */
    fun remote(path: String): String =
        ShareRules.childPath(root, path.trimStart('/')).split('/').filter { it.isNotEmpty() }.joinToString("\\")

    override fun toString(): String = "SmbAccount($host:$port/$share, user $user)"
}

/** One [SmbSession] per account, so browsing and playback share a connection. */
object SmbSessions {
    private val client by lazy {
        SMBClient(
            SmbConfig.builder()
                .withTimeout(20, TimeUnit.SECONDS)
                .withSoTimeout(30, TimeUnit.SECONDS)
                .build(),
        )
    }
    private val sessions = ConcurrentHashMap<SmbAccount, SmbSession>()

    fun session(account: SmbAccount): SmbSession = sessions.getOrPut(account) { SmbSession(account) { client } }
}

/**
 * A logged-in connection to one share. smbj blocks, so every call is synchronized and runs on the IO dispatcher (or the
 * bridge's own threads); a failed call reconnects once before giving up.
 */
class SmbSession internal constructor(private val account: SmbAccount, private val client: () -> SMBClient) {
    private var connection: Connection? = null
    private var session: Session? = null
    private var share: DiskShare? = null
    private val files = mutableMapOf<String, File>()

    @Synchronized
    private fun connected(): DiskShare {
        share?.takeIf { it.isConnected }?.let { return it }
        reset()
        try {
            val connection = client().connect(account.host, account.port).also { connection = it }
            val auth = if (account.user.isEmpty() && account.password.isEmpty()) {
                AuthenticationContext.guest()
            } else {
                AuthenticationContext(account.user, account.password.toCharArray(), null)
            }
            val session = connection.authenticate(auth).also { session = it }
            val disk = session.connectShare(account.share) as? DiskShare ?: throw ShareException.NoShare(account.share)
            share = disk
            return disk
        } catch (e: Exception) {
            reset()
            throw mapped(e)
        }
    }

    @Synchronized
    private fun reset() {
        files.values.forEach { runCatching { it.close() } }
        files.clear()
        runCatching { share?.close() }
        runCatching { session?.close() }
        runCatching { connection?.close() }
        share = null
        session = null
        connection = null
    }

    @Synchronized
    private fun <T> retrying(work: (DiskShare) -> T): T = try {
        work(connected())
    } catch (e: ShareException.Unauthorized) {
        throw e
    } catch (e: Exception) {
        reset()
        try {
            work(connected())
        } catch (e: Exception) {
            throw mapped(e)
        }
    }

    /** A folder's folders and video files, with the shared rules applied. */
    suspend fun list(path: String): List<ShareEntry> = withContext(Dispatchers.IO) {
        val remote = account.remote(path)
        val raw = retrying { it.list(remote) }
            .filter { it.fileName != "." && it.fileName != ".." }
            .mapNotNull {
                val folder = it.fileAttributes and FileAttributes.FILE_ATTRIBUTE_DIRECTORY.value != 0L
                val hidden = it.fileAttributes and FileAttributes.FILE_ATTRIBUTE_HIDDEN.value != 0L
                if (hidden && !folder) return@mapNotNull null
                ShareRawEntry(it.fileName, folder, if (folder) null else it.endOfFile)
            }
        ShareRules.build(path, raw)
    }

    private fun file(share: DiskShare, path: String): File = files.getOrPut(path) {
        share.openFile(
            account.remote(path),
            EnumSet.of(AccessMask.GENERIC_READ),
            null,
            SMB2ShareAccess.ALL,
            SMB2CreateDisposition.FILE_OPEN,
            null,
        )
    }

    /** Blocking: the file's size. */
    fun size(path: String): Long = retrying { file(it, path).fileInformation.standardInformation.endOfFile }

    /** Blocking: up to [length] bytes at [offset] into [buffer]; the count read (0 at the end). */
    fun read(path: String, offset: Long, buffer: ByteArray, length: Int): Int =
        retrying { file(it, path).read(buffer, offset, 0, length) }.coerceAtLeast(0)

    private fun mapped(e: Exception): Exception = when {
        e is ShareException -> e
        e is SMBApiException -> when (e.status) {
            NtStatus.STATUS_LOGON_FAILURE, NtStatus.STATUS_ACCESS_DENIED -> ShareException.Unauthorized()
            NtStatus.STATUS_BAD_NETWORK_NAME -> ShareException.NoShare(account.share)
            NtStatus.STATUS_OBJECT_NAME_NOT_FOUND, NtStatus.STATUS_OBJECT_PATH_NOT_FOUND -> ShareException.NotFound()
            else -> e
        }
        else -> e
    }
}

/**
 * The byte-range bridge between SMB and the players: a loopback HTTP server that answers `GET`/`HEAD` with `Range`
 * from an SMB file. Each played file gets an unguessable token in its URL. The socket is checked before every play
 * and reopened when it was closed.
 */
class SmbBridge {
    private val files = ConcurrentHashMap<String, Pair<SmbAccount, String>>()
    private val workers = Executors.newCachedThreadPool { Thread(it, "smb-bridge").apply { isDaemon = true } }
    private var server: ServerSocket? = null

    /** A loopback URL that plays [path] from the share. */
    fun url(account: SmbAccount, path: String): String {
        val port = running()
        if (files.size > 500) files.clear()
        val token = UUID.randomUUID().toString().replace("-", "")
        files[token] = account to path
        return "http://127.0.0.1:$port/$token/${ShareRules.encodeSegment(ShareRules.lastSegment(path))}"
    }

    @Synchronized
    private fun running(): Int {
        server?.takeIf { !it.isClosed && it.isBound }?.let { return it.localPort }
        val socket = ServerSocket(0, 50, InetAddress.getLoopbackAddress())
        server = socket
        workers.execute {
            while (!socket.isClosed) {
                val client = runCatching { socket.accept() }.getOrNull() ?: break
                workers.execute { client.use { serve(it) } }
            }
        }
        return socket.localPort
    }

    private fun serve(socket: Socket) {
        socket.soTimeout = 30_000
        val input = BufferedInputStream(socket.getInputStream())
        val lines = generateSequence { readLine(input) }.takeWhile { it.isNotEmpty() }.take(100).toList()
        val request = lines.firstOrNull()?.split(' ') ?: return
        if (request.size < 2) return
        val (method, target) = request
        val out = socket.getOutputStream()
        val token = target.trimStart('/').substringBefore('/')
        val file = files[token]
        if ((method != "GET" && method != "HEAD") || file == null) {
            out.head("404 Not Found", listOf("Content-Length: 0"))
            return
        }
        val range = lines.drop(1).firstOrNull { it.lowercase().startsWith("range:") }?.substringAfter(':')?.trim()
        val (account, path) = file
        val session = SmbSessions.session(account)
        try {
            val size = session.size(path)
            val span = byteRange(range, size)
            if (span == null) {
                out.head("416 Range Not Satisfiable", listOf("Content-Range: bytes */$size", "Content-Length: 0"))
                return
            }
            val (start, end) = span
            val length = if (size == 0L) 0 else end - start + 1
            out.head(
                if (range == null) "200 OK" else "206 Partial Content",
                listOfNotNull(
                    "Content-Type: ${contentType(path)}",
                    "Content-Length: $length",
                    "Accept-Ranges: bytes",
                    if (range != null) "Content-Range: bytes $start-$end/$size" else null,
                ),
            )
            if (method != "GET") return
            val buffer = ByteArray(CHUNK)
            var offset = start
            while (offset <= end && size > 0) {
                val want = minOf(CHUNK.toLong(), end - offset + 1).toInt()
                val read = session.read(path, offset, buffer, want)
                if (read <= 0) break
                out.write(buffer, 0, read)
                offset += read
            }
            out.flush()
        } catch (e: Exception) {
            // The player closing its connection mid-file lands here too.
            logcat(LogPriority.DEBUG) { "SMB bridge: ${e.javaClass.simpleName}" }
        }
    }

    private fun OutputStream.head(status: String, headers: List<String>) {
        val text = buildString {
            append("HTTP/1.1 ").append(status).append("\r\n")
            headers.forEach { append(it).append("\r\n") }
            append("Connection: close\r\n\r\n")
        }
        write(text.toByteArray(Charsets.ISO_8859_1))
        flush()
    }

    private fun readLine(input: BufferedInputStream): String? {
        val line = StringBuilder()
        while (line.length < 8192) {
            val c = input.read()
            if (c < 0) return if (line.isEmpty()) null else line.toString()
            if (c == '\n'.code) return line.toString().trimEnd('\r')
            line.append(c.toChar())
        }
        return line.toString()
    }

    companion object {
        private const val CHUNK = 1 shl 20

        /** `bytes=a-b`, `bytes=a-` or `bytes=-n` as an inclusive range in [size]; the whole file without a header. */
        fun byteRange(header: String?, size: Long): Pair<Long, Long>? {
            if (header == null) return 0L to maxOf(size - 1, 0L)
            if (!header.lowercase().startsWith("bytes=") || size <= 0) return null
            val parts = header.substring(6).split(',').first().split('-').map { it.trim() }
            if (parts.size != 2) return null
            if (parts[0].isEmpty()) {
                val suffix = parts[1].toLongOrNull()?.takeIf { it > 0 } ?: return null
                return size - minOf(suffix, size) to size - 1
            }
            val start = parts[0].toLongOrNull()?.takeIf { it < size } ?: return null
            val end = parts[1].toLongOrNull()?.let { minOf(it, size - 1) } ?: (size - 1)
            return if (end >= start) start to end else null
        }

        fun contentType(path: String): String = when (ShareRules.extension(path)) {
            "mkv" -> "video/x-matroska"
            "mp4", "m4v" -> "video/mp4"
            "mov" -> "video/quicktime"
            "webm" -> "video/webm"
            "avi" -> "video/x-msvideo"
            "ts" -> "video/mp2t"
            "vtt" -> "text/vtt"
            "srt" -> "application/x-subrip"
            "ass", "ssa" -> "text/x-ssa"
            else -> "application/octet-stream"
        }
    }
}
