package mihon.feature.media.runtime

import okhttp3.Dns
import okhttp3.HttpUrl
import java.net.Inet4Address
import java.net.Inet6Address
import java.net.InetAddress
import java.net.UnknownHostException

/** A request a media source may not make: another scheme, a local name, or a loopback/private/link-local address. */
class MediaBlockedAddressException(message: String) : UnknownHostException(message)

/**
 * Keeps media sources off the device and the local network (docs/MEDIA-HOST.md, `http`): the URL is checked before
 * every hop, and [dns] refuses names that resolve to a non-public address, so a public name pointing at 192.168.x.x
 * is refused too.
 */
object MediaNetworkGuard {

    private val LOCAL_SUFFIXES = listOf(".localhost", ".local", ".internal", ".lan", ".home.arpa")

    /** Throws [MediaBlockedAddressException] when [url] may not be fetched. */
    fun check(url: HttpUrl) {
        if (url.scheme != "http" && url.scheme != "https") refuse(url.host, "only http and https URLs can be fetched")
        val host = url.host.trimEnd('.').lowercase()
        if (host.isEmpty()) refuse(host, "the URL has no host")
        if (host == "localhost" || LOCAL_SUFFIXES.any(host::endsWith)) refuse(host, "local hosts cannot be fetched")
        literalAddress(host)?.let {
            if (isBlocked(it)) refuse(host, "private and loopback addresses cannot be fetched")
        }
    }

    /** True for loopback, private, link-local, CGNAT, unique-local, multicast and unspecified addresses. */
    fun isBlocked(address: InetAddress): Boolean {
        if (address.isLoopbackAddress || address.isAnyLocalAddress || address.isLinkLocalAddress ||
            address.isSiteLocalAddress || address.isMulticastAddress
        ) {
            return true
        }
        val bytes = address.address
        return when (address) {
            is Inet4Address -> blockedV4(bytes)
            is Inet6Address -> {
                val first = bytes[0].toInt() and 0xff
                when {
                    // fc00::/7 unique local
                    first and 0xfe == 0xfc -> true
                    // IPv4-mapped and IPv4-compatible
                    bytes.copyOfRange(0, 10).all { it.toInt() == 0 } &&
                        (
                            (bytes[10].toInt() and 0xff == 0xff && bytes[11].toInt() and 0xff == 0xff) ||
                                (bytes[10].toInt() == 0 && bytes[11].toInt() == 0)
                            ) ->
                        blockedV4(bytes.copyOfRange(12, 16))
                    else -> false
                }
            }
            else -> false
        }
    }

    private fun blockedV4(bytes: ByteArray): Boolean {
        val a = bytes[0].toInt() and 0xff
        val b = bytes[1].toInt() and 0xff
        return a == 0 || a == 10 || a == 127 || (a == 169 && b == 254) || (a == 172 && b in 16..31) ||
            (a == 192 && b == 168) || (a == 100 && b in 64..127) || a >= 224
    }

    /** Wraps [base] so names resolving to a blocked address fail like a DNS error. */
    fun dns(base: Dns): Dns = Dns { hostname ->
        val addresses = base.lookup(hostname)
        if (addresses.any(::isBlocked)) refuse(hostname, "it resolves to a private or loopback address")
        addresses
    }

    private fun literalAddress(host: String): InetAddress? {
        val bare = host.removePrefix("[").removeSuffix("]")
        val looksLiteral = bare.contains(':') || bare.matches(Regex("""\d{1,3}(\.\d{1,3}){3}"""))
        // getByName doesn't touch the network for literals
        return if (looksLiteral) runCatching { InetAddress.getByName(bare) }.getOrNull() else null
    }

    private fun refuse(host: String, reason: String): Nothing =
        throw MediaBlockedAddressException("refused address $host: $reason")
}
