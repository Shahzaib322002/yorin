package mihon.feature.transfer

import java.net.Inet4Address
import java.net.Inet6Address
import java.net.InetAddress
import java.net.NetworkInterface
import java.security.MessageDigest

/**
 * One transfer offer on the TV: a one-time token and key, valid for [TTL_MS]. It accepts exactly one sealed body;
 * after that, after it expires or after too many bad attempts, everything is refused.
 */
class TransferSession(
    val token: String = TransferCrypto.newToken(),
    val key: ByteArray = TransferCrypto.newKey(),
    private val now: () -> Long = System::currentTimeMillis,
    val expiresAt: Long = now() + TTL_MS,
) {
    sealed interface Outcome {
        class Accepted(val plain: ByteArray) : Outcome
        data class Rejected(val status: Int, val reason: String) : Outcome
    }

    private var used = false
    private var failures = 0

    val isOpen: Boolean @Synchronized get() = !used && failures < MAX_FAILURES && now() <= expiresAt

    @Synchronized
    fun receive(tokenHeader: String?, body: ByteArray): Outcome {
        if (used) return Outcome.Rejected(410, "Already used")
        if (now() > expiresAt) return Outcome.Rejected(410, "Expired")
        if (failures >= MAX_FAILURES) return Outcome.Rejected(429, "Too many attempts")
        val tokenOk = tokenHeader != null &&
            MessageDigest.isEqual(tokenHeader.encodeToByteArray(), token.encodeToByteArray())
        if (!tokenOk) {
            failures++
            return Outcome.Rejected(403, "Bad token")
        }
        val plain = runCatching { TransferCrypto.open(key, token, body) }.getOrNull()
        if (plain == null) {
            failures++
            return Outcome.Rejected(400, "Bad payload")
        }
        used = true
        return Outcome.Accepted(plain)
    }

    fun invite(host: String, port: Int) = TransferInvite(host, port, token, key)

    companion object {
        const val TTL_MS = 5 * 60_000L
        const val MAX_FAILURES = 5
    }
}

object LanAddress {
    /** Only peers on the local network: private IPv4, link-local, unique-local IPv6 or loopback. */
    fun isLocalPeer(address: InetAddress): Boolean {
        if (address.isLoopbackAddress || address.isSiteLocalAddress || address.isLinkLocalAddress) return true
        if (address is Inet6Address) {
            val first = address.address[0].toInt() and 0xFF
            return first and 0xFE == 0xFC // fc00::/7
        }
        if (address is Inet4Address) {
            val b = address.address
            // 100.64.0.0/10 (carrier-grade NAT, used by some mesh routers)
            return (b[0].toInt() and 0xFF) == 100 && (b[1].toInt() and 0xC0) == 64
        }
        return false
    }

    /** The TV's private IPv4 address on Wi-Fi or Ethernet, if it has one. */
    fun current(): Inet4Address? = runCatching {
        NetworkInterface.getNetworkInterfaces().toList()
            .filter { it.isUp && !it.isLoopback && !it.isVirtual }
            .sortedBy { if (it.name.startsWith("wlan") || it.name.startsWith("eth")) 0 else 1 }
            .flatMap { it.inetAddresses.toList() }
            .filterIsInstance<Inet4Address>()
            .firstOrNull { it.isSiteLocalAddress }
    }.getOrNull()
}
