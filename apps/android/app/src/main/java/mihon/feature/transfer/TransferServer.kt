package mihon.feature.transfer

import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch
import java.io.ByteArrayOutputStream
import java.io.DataInputStream
import java.io.InputStream
import java.net.InetAddress
import java.net.ServerSocket
import java.net.Socket

/**
 * A one-endpoint HTTP/1.1 server for [TransferSession]: `POST /transfer` with the token in [TransferInvite.TOKEN_HEADER]
 * and the sealed payload as the body. Listens on the LAN address only (random port) and refuses peers that aren't on
 * the local network. Bodies are never logged.
 */
class TransferServer(
    private val session: TransferSession,
    private val bindAddress: InetAddress,
    private val scope: CoroutineScope,
    private val onPayload: (ByteArray) -> Unit,
) {
    private var socket: ServerSocket? = null
    private var job: Job? = null

    /** Starts listening; returns the port. */
    fun start(): Int {
        val server = ServerSocket(0, BACKLOG, bindAddress)
        socket = server
        job = scope.launch(Dispatchers.IO) {
            while (!server.isClosed) {
                val client = runCatching { server.accept() }.getOrNull() ?: break
                launch { client.use { handle(it) } }
            }
        }
        return server.localPort
    }

    fun stop() {
        runCatching { socket?.close() }
        socket = null
        job?.cancel()
    }

    private fun handle(client: Socket) {
        client.soTimeout = READ_TIMEOUT_MS
        if (!LanAddress.isLocalPeer(client.inetAddress)) return reply(client, 403, "Not on the local network")
        val input = DataInputStream(client.getInputStream().buffered())
        val head = readHead(input) ?: return reply(client, 400, "Bad request")
        val lines = head.split("\r\n")
        val request = lines.first().split(' ')
        if (request.size < 2 || request[0] != "POST" || request[1] != TransferInvite.PATH) {
            return reply(client, 404, "Not found")
        }
        val headers = lines.drop(1).mapNotNull { line ->
            val i = line.indexOf(':')
            if (i <= 0) null else line.substring(0, i).trim().lowercase() to line.substring(i + 1).trim()
        }.toMap()
        if (!session.isOpen) return reply(client, 410, "Closed")
        val length = headers["content-length"]?.toLongOrNull()
            ?: return reply(client, 411, "Length required")
        if (length <= 0 || length > MAX_BODY) return reply(client, 413, "Too large")
        if (headers["expect"].equals("100-continue", ignoreCase = true)) {
            client.getOutputStream().apply {
                write("HTTP/1.1 100 Continue\r\n\r\n".encodeToByteArray())
                flush()
            }
        }
        val body = ByteArray(length.toInt())
        runCatching { input.readFully(body) }.onFailure { return reply(client, 400, "Short body") }
        when (val outcome = session.receive(headers[TransferInvite.TOKEN_HEADER.lowercase()], body)) {
            is TransferSession.Outcome.Rejected -> reply(client, outcome.status, outcome.reason)
            is TransferSession.Outcome.Accepted -> {
                reply(client, 200, null)
                stop()
                onPayload(outcome.plain)
            }
        }
    }

    private fun readHead(input: InputStream): String? {
        val out = ByteArrayOutputStream()
        var match = 0
        while (out.size() < MAX_HEAD) {
            val b = input.read()
            if (b < 0) return null
            out.write(b)
            match = when {
                b == '\r'.code && (match == 0 || match == 2) -> match + 1
                b == '\n'.code && (match == 1 || match == 3) -> match + 1
                b == '\r'.code -> 1
                else -> 0
            }
            if (match == 4) return out.toString(Charsets.US_ASCII.name()).removeSuffix("\r\n\r\n")
        }
        return null
    }

    private fun reply(client: Socket, status: Int, error: String?) {
        val body = if (error == null) """{"ok":true}""" else """{"ok":false,"error":"$error"}"""
        val text = "HTTP/1.1 $status ${if (status == 200) "OK" else "Error"}\r\n" +
            "Content-Type: application/json\r\nContent-Length: ${body.length}\r\nConnection: close\r\n\r\n$body"
        runCatching {
            client.getOutputStream().apply {
                write(text.encodeToByteArray())
                flush()
            }
        }
    }

    private companion object {
        const val BACKLOG = 4
        const val READ_TIMEOUT_MS = 60_000
        const val MAX_HEAD = 16 * 1024
        const val MAX_BODY = 128L * 1024 * 1024
    }
}
