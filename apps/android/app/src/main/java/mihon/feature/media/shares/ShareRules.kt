package mihon.feature.media.shares

import org.w3c.dom.Element
import org.w3c.dom.Node
import java.io.ByteArrayInputStream
import java.security.MessageDigest
import java.util.Base64
import javax.xml.parsers.DocumentBuilderFactory

/** `webdav` or `smb`. */
enum class ShareKind(val raw: String, val displayName: String) {
    WEBDAV("webdav", "WebDAV"),
    SMB("smb", "SMB"),
    ;

    companion object {
        fun from(raw: String): ShareKind = entries.firstOrNull { it.raw == raw } ?: WEBDAV
    }
}

/** An SMB address split up: `smb://host[:port]/share[/path]`. */
data class SmbAddress(val url: String, val host: String, val share: String, val path: String) {
    val hostName: String get() = ShareRules.hostOfAuthority(host)
    val port: Int? get() = host.substringAfterLast(':', "").takeIf { host.contains(':') }?.toIntOrNull()
}

/** A subtitle file next to a video with the same base name (`Movie.srt`, `Movie.en.srt`). */
data class ShareSubtitle(val name: String, val path: String, val lang: String?)

/** A folder or a video file in a share. [path] is the decoded path inside the share (`/Movies/Alien.mkv`). */
data class ShareEntry(
    val name: String,
    val path: String,
    val folder: Boolean,
    val size: Long?,
    val subtitles: List<ShareSubtitle> = emptyList(),
) {
    /** The title a video gets in the library. */
    val title: String get() = if (folder) name else ShareRules.fileTitle(name)
}

/** One entry as a server lists it, before the rules. */
data class ShareRawEntry(val name: String, val folder: Boolean, val size: Long?)

/**
 * Shared folders (`docs/MEDIA_SERVERS.md`, Part 2): WebDAV and SMB shares from a NAS or a PC. Every rule here is
 * checked against `contracts/fixtures/webdav/expected.json`, the answer key desktop and iOS use too.
 */
object ShareRules {
    val VIDEO_EXTENSIONS = setOf("mkv", "mp4", "webm", "avi", "m4v", "mov", "ts")
    val SUBTITLE_EXTENSIONS = setOf("srt", "ass", "ssa", "vtt")

    /** NAS bookkeeping folders, left out like dot files. */
    private val HIDDEN = setOf(
        "@eadir",
        "#recycle",
        "#snapshot",
        "\$recycle.bin",
        "system volume information",
        "lost+found",
    )

    /**
     * `md5("<kind>/<url>/<user>")` as a Tachiyomi source id (first 8 bytes, big endian, sign bit cleared), the rule the
     * Stremio and Jellyfin source ids follow.
     */
    fun sourceId(kind: ShareKind, url: String, user: String): Long {
        val digest = MessageDigest.getInstance("MD5").digest("${kind.raw}/$url/$user".toByteArray())
        var high = 0L
        for (i in 0 until 8) high = (high shl 8) or (digest[i].toLong() and 0xff)
        return high and Long.MAX_VALUE
    }

    /**
     * A typed WebDAV address as the base URL every request starts from: trimmed; `dav(s)://` and `webdav(s)://` read as
     * http(s); no scheme → `http://` on a home network (localhost, private IPv4, `.local`, `.lan`), else `https://`;
     * http(s) only; scheme and host lower-cased; a `user:password@` part, the query and the fragment dropped; each path
     * segment percent-encoded once; no trailing slash.
     */
    fun normalizeWebDav(input: String): String? {
        val raw = input.trim()
        if (raw.isEmpty()) return null
        var scheme = ""
        var rest = raw
        raw.indexOf("://").takeIf { it >= 0 }?.let {
            scheme = raw.substring(0, it).lowercase()
            rest = raw.substring(it + 3)
        }
        rest = rest.split('?', '#').first()
        val slash = rest.indexOf('/')
        val authorityRaw = if (slash >= 0) rest.substring(0, slash) else rest
        val path = if (slash >= 0) rest.substring(slash) else ""
        val authority = authorityRaw.substringAfterLast('@').lowercase()
        if (authority.isEmpty() || authority.any { it.isWhitespace() }) return null
        val finalScheme = when (scheme) {
            "" -> if (isHomeNetwork(authority)) "http" else "https"
            "http", "dav", "webdav" -> "http"
            "https", "davs", "webdavs" -> "https"
            else -> return null
        }
        val encoded = path.split('/')
            .filter { it.isNotEmpty() }
            .joinToString("") { "/" + encodeSegment(decodePercent(it)) }
        return "$finalScheme://$authority$encoded"
    }

    /**
     * A typed SMB address: `smb://host/share/path`, `host/share`, or `\\host\share\path`; host lower-cased, a `user@`
     * part dropped, no trailing slash. Null without a share name or with another scheme.
     */
    fun normalizeSmb(input: String): SmbAddress? {
        var raw = input.trim()
        if (raw.startsWith("\\\\")) {
            raw = raw.substring(2).replace('\\', '/')
        } else {
            val i = raw.indexOf("://")
            if (i >= 0) {
                if (raw.substring(0, i).lowercase() != "smb") return null
                raw = raw.substring(i + 3)
            }
        }
        val parts = raw.split('/').filter { it.isNotEmpty() }
        if (parts.size < 2) return null
        val host = parts[0].substringAfterLast('@').lowercase()
        if (host.isEmpty() || host.any { it.isWhitespace() }) return null
        val share = parts[1]
        val rest = parts.drop(2)
        val path = if (rest.isEmpty()) "/" else "/" + rest.joinToString("/")
        val url = "smb://$host/$share" + if (rest.isEmpty()) "" else path
        return SmbAddress(url = url, host = host, share = share, path = path)
    }

    private fun isHomeNetwork(authority: String): Boolean {
        val host = hostOfAuthority(authority)
        if (host == "localhost" || host.endsWith(".local") || host.endsWith(".lan")) return true
        val parts = host.split('.')
        val numbers = parts.mapNotNull { it.toIntOrNull()?.takeIf { n -> n in 0..255 } }
        if (parts.size != 4 || numbers.size != 4) return false
        return numbers[0] == 10 || (numbers[0] == 192 && numbers[1] == 168) || numbers[0] == 127 ||
            (numbers[0] == 172 && numbers[1] in 16..31)
    }

    fun hostOfAuthority(authority: String): String {
        val a = authority.substringAfterLast('@')
        val colon = a.lastIndexOf(':')
        if (colon >= 0 && a.substring(colon + 1).all { it.isDigit() }) return a.substring(0, colon)
        return a
    }

    /** The name a new share gets: its host, without a port. */
    fun shareName(url: String): String = hostOfAuthority(url.substringAfter("://").substringBefore('/'))

    /** `Basic base64(user:password)` (UTF-8), or null for a share without an account. */
    fun basicAuth(user: String, password: String): String? {
        if (user.isEmpty() && password.isEmpty()) return null
        return "Basic " + Base64.getEncoder().encodeToString("$user:$password".toByteArray(Charsets.UTF_8))
    }

    /** The URL of a path inside a WebDAV share: each segment percent-encoded; a folder ends with `/`. */
    fun fileUrl(base: String, path: String, folder: Boolean): String {
        val joined = path.split('/').filter { it.isNotEmpty() }.map(::encodeSegment)
        var url = base + "/" + joined.joinToString("/")
        if (folder && joined.isNotEmpty()) url += "/"
        return url
    }

    /** Percent-encodes one path segment (RFC 3986 unreserved characters stay). */
    fun encodeSegment(s: String): String {
        val out = StringBuilder()
        for (b in s.toByteArray(Charsets.UTF_8)) {
            val c = b.toInt() and 0xff
            val ch = c.toChar()
            if (c < 0x80 && (ch.isLetterOrDigit() || ch == '-' || ch == '.' || ch == '_' || ch == '~')) {
                out.append(ch)
            } else {
                out.append('%').append("%02X".format(c))
            }
        }
        return out.toString()
    }

    /** Decodes `%XX` escapes as UTF-8 (a `+` stays a `+`; a stray `%` stays as typed). */
    fun decodePercent(s: String): String {
        val bytes = s.toByteArray(Charsets.UTF_8)
        val out = java.io.ByteArrayOutputStream(bytes.size)
        var i = 0
        while (i < bytes.size) {
            if (bytes[i] == '%'.code.toByte() && i + 2 < bytes.size) {
                val h = Character.digit(bytes[i + 1].toInt(), 16)
                val l = Character.digit(bytes[i + 2].toInt(), 16)
                if (h >= 0 && l >= 0) {
                    out.write(h * 16 + l)
                    i += 3
                    continue
                }
            }
            out.write(bytes[i].toInt())
            i++
        }
        return String(out.toByteArray(), Charsets.UTF_8)
    }

    // MARK: listing rules

    /** The lower-cased extension after the last dot. */
    fun extension(name: String): String? {
        val dot = name.lastIndexOf('.')
        if (dot <= 0 || dot == name.length - 1) return null
        return name.substring(dot + 1).lowercase()
    }

    private fun stem(name: String): String =
        if (extension(name) != null) name.substring(0, name.lastIndexOf('.')) else name

    fun isVideo(name: String) = extension(name) in VIDEO_EXTENSIONS
    fun isSubtitle(name: String) = extension(name) in SUBTITLE_EXTENSIONS
    fun isHidden(name: String) = name.startsWith(".") || name.lowercase() in HIDDEN

    /** `folder` + `/` + `name` (`/` is the root). */
    fun childPath(folder: String, name: String): String = folder.trimEnd('/') + "/" + name

    /** The parent folder of a path (`/` for a top-level entry). */
    fun parentPath(path: String): String {
        val p = path.trimEnd('/')
        val slash = p.lastIndexOf('/')
        return if (slash <= 0) "/" else p.substring(0, slash)
    }

    fun lastSegment(path: String): String = path.split('/').lastOrNull { it.isNotEmpty() }.orEmpty()

    /** Applies the rules to a folder's raw entries. */
    fun build(folder: String, raw: List<ShareRawEntry>): List<ShareEntry> {
        val visible = raw.filterNot { isHidden(it.name) }
        val subs = visible.filter { !it.folder && isSubtitle(it.name) }.sortedWith(NATURAL_BY_NAME)
        val folders = visible.filter { it.folder }
            .map { ShareEntry(it.name, childPath(folder, it.name), true, null) }
            .sortedWith { a, b -> naturalCompare(a.name, b.name) }
        val videos = visible.filter { !it.folder && isVideo(it.name) }
            .map { video ->
                val base = stem(video.name)
                val subtitles = subs.mapNotNull { sub ->
                    subtitleLang(base, stem(sub.name))?.let {
                        ShareSubtitle(sub.name, childPath(folder, sub.name), it.value)
                    }
                }
                ShareEntry(video.name, childPath(folder, video.name), false, video.size, subtitles)
            }
            .sortedWith { a, b -> naturalCompare(a.name, b.name) }
        return folders + videos
    }

    private val NATURAL_BY_NAME = Comparator<ShareRawEntry> { a, b -> naturalCompare(a.name, b.name) }

    private class Lang(val value: String?)

    /** A [Lang] when a subtitle's base name belongs to the video's (equal, or the video's plus `.lang…`). */
    private fun subtitleLang(video: String, sub: String): Lang? {
        val v = video.lowercase()
        val s = sub.lowercase()
        if (s == v) return Lang(null)
        if (!s.startsWith("$v.")) return null
        val rest = sub.codePoints().toArray().drop(video.codePointCount(0, video.length) + 1)
            .joinToString("") { String(Character.toChars(it)) }
        return Lang(rest.split('.').first().ifEmpty { null })
    }

    /** The entries whose name contains [query] (case-insensitive); a blank query keeps them all. */
    fun search(entries: List<ShareEntry>, query: String): List<ShareEntry> {
        val q = query.trim().lowercase()
        return if (q.isEmpty()) entries else entries.filter { it.name.lowercase().contains(q) }
    }

    /**
     * Natural order on names: lower-cased, digit runs compared as numbers ("Episode 2" before "Episode 10"), other
     * runs by Unicode scalar; ties broken by the raw names.
     */
    fun naturalCompare(a: String, b: String): Int {
        val ca = chunks(a.lowercase())
        val cb = chunks(b.lowercase())
        for (i in 0 until minOf(ca.size, cb.size)) {
            val (dx, x) = ca[i]
            val (dy, y) = cb[i]
            val order = if (dx && dy) {
                val nx = x.trimStart('0')
                val ny = y.trimStart('0')
                if (nx.length != ny.length) nx.length.compareTo(ny.length) else scalarCompare(nx, ny)
            } else {
                scalarCompare(x, y)
            }
            if (order != 0) return order
        }
        if (ca.size != cb.size) return ca.size.compareTo(cb.size)
        return scalarCompare(a, b)
    }

    private fun scalarCompare(a: String, b: String): Int {
        val x = a.codePoints().toArray()
        val y = b.codePoints().toArray()
        for (i in 0 until minOf(x.size, y.size)) {
            if (x[i] != y[i]) return x[i].compareTo(y[i])
        }
        return x.size.compareTo(y.size)
    }

    private fun chunks(s: String): List<Pair<Boolean, String>> {
        val out = mutableListOf<Pair<Boolean, StringBuilder>>()
        var i = 0
        while (i < s.length) {
            val cp = s.codePointAt(i)
            val digit = cp in '0'.code..'9'.code
            val last = out.lastOrNull()
            if (last != null && last.first == digit) {
                last.second.appendCodePoint(cp)
            } else {
                out += digit to StringBuilder().appendCodePoint(cp)
            }
            i += Character.charCount(cp)
        }
        return out.map { it.first to it.second.toString() }
    }

    /** Words that end a release name's title part (resolution, source, codec). */
    private val STOP = setOf(
        "2160p", "1440p", "1080p", "1080i", "720p", "576p", "480p", "360p", "4k", "uhd", "hdr", "hdr10", "bluray",
        "bdrip", "brrip", "bdremux", "remux", "web-dl", "webdl", "webrip", "hdtv", "dvdrip", "x264", "x265", "h264",
        "h265", "hevc", "xvid",
    )

    /**
     * A title from a video's file name: `Alien.1979.Directors.Cut.1080p.BluRay.x264-GROUP.mkv` → `Alien (1979)`,
     * `Some_Show_S01E02_The_Pilot.mkv` → `Some Show S01E02`. Bracketed parts go; the words split on spaces, dots and
     * underscores; the title ends at a year (kept as `(1979)`), an `S01E02` tag (kept) or a release word (dropped),
     * never at the first word.
     */
    fun fileTitle(name: String): String {
        val base = if (isVideo(name)) stem(name) else name
        val cleaned = StringBuilder()
        var i = 0
        while (i < base.length) {
            val close = when (base[i]) {
                '[' -> ']'
                '{' -> '}'
                else -> null
            }
            if (close != null) {
                val end = base.indexOf(close, i + 1)
                if (end >= 0) {
                    cleaned.append(' ')
                    i = end + 1
                    continue
                }
            }
            cleaned.append(base[i])
            i++
        }
        val words = cleaned.split(' ', '.', '_').filter { it.isNotEmpty() }
        val kept = mutableListOf<String>()
        var tail: String? = null
        for ((index, word) in words.withIndex()) {
            if (index > 0) {
                val bare = word.removePrefix("(").removeSuffix(")")
                val year = bare.takeIf { it.length == 4 && it.all { c -> c in '0'..'9' } }?.toInt()
                if (year != null && year in 1900..2099) {
                    tail = "($year)"
                    break
                }
                val episode = episodeTag(word)
                if (episode != null) {
                    tail = "S%02dE%02d".format(episode.first, episode.second)
                    break
                }
                val lower = word.lowercase()
                if (lower in STOP || lower.substringBefore('-') in STOP) break
            }
            kept += word
        }
        val title = kept.joinToString(" ").trim(' ', '-', '–', '_', '.')
        if (title.isEmpty()) return base.trim()
        return if (tail != null) "$title $tail" else title
    }

    /** `S01E02` / `s2e3` → (1, 2) / (2, 3). */
    private fun episodeTag(word: String): Pair<Int, Int>? {
        val lower = word.lowercase()
        if (!lower.startsWith("s")) return null
        val e = lower.indexOf('e', 1)
        if (e < 0) return null
        val season = lower.substring(1, e)
        val episode = lower.substring(e + 1)
        if (season.length !in 1..2 || episode.length !in 1..3) return null
        if (!season.all { it in '0'..'9' } || !episode.all { it in '0'..'9' }) return null
        return season.toInt() to episode.toInt()
    }
}

/** `PROPFIND` (`Depth: 1`) and its `multistatus` answer, read namespace-agnostically and only from the 200 propstat. */
object WebDavPropfind {
    val BODY =
        "<?xml version=\"1.0\" encoding=\"utf-8\"?><D:propfind xmlns:D=\"DAV:\"><D:prop><D:resourcetype/>" +
            "<D:getcontentlength/><D:getlastmodified/></D:prop></D:propfind>"
    const val CONTENT_TYPE = "application/xml; charset=utf-8"

    data class Response(val href: String, val folder: Boolean, val size: Long?)

    class NotMultistatus : Exception("not a WebDAV answer")

    /** The responses of a `multistatus` document. Throws [NotMultistatus] when it isn't one. */
    fun parse(xml: String): List<Response> {
        val factory = DocumentBuilderFactory.newInstance().apply {
            isNamespaceAware = true
            isExpandEntityReferences = false
            runCatching { setFeature("http://apache.org/xml/features/disallow-doctype-decl", true) }
        }
        val document = try {
            factory.newDocumentBuilder().parse(ByteArrayInputStream(xml.toByteArray(Charsets.UTF_8)))
        } catch (e: Exception) {
            throw NotMultistatus()
        }
        val root = document.documentElement
        if (root == null || local(root) != "multistatus") throw NotMultistatus()
        return children(root, "response").mapNotNull { response ->
            val href = children(response, "href").firstOrNull()?.textContent?.trim().orEmpty()
            if (href.isEmpty()) return@mapNotNull null
            var folder = false
            var size: Long? = null
            for (propstat in children(response, "propstat")) {
                val status = children(propstat, "status").firstOrNull()?.textContent?.trim().orEmpty()
                val code = status.split(Regex("\\s+")).getOrNull(1) ?: "200"
                if (code != "200") continue
                for (prop in children(propstat, "prop")) {
                    children(prop, "resourcetype").forEach { type ->
                        if (children(type, "collection").isNotEmpty()) folder = true
                    }
                    children(prop, "getcontentlength").firstOrNull()?.textContent?.trim()?.toLongOrNull()?.let {
                        size = it
                    }
                }
            }
            Response(href, folder, size)
        }
    }

    private fun local(node: Node): String = (node.localName ?: node.nodeName.substringAfter(':')).lowercase()

    private fun children(parent: Element, name: String): List<Element> {
        val out = mutableListOf<Element>()
        val nodes = parent.childNodes
        for (i in 0 until nodes.length) {
            val node = nodes.item(i)
            if (node is Element && local(node) == name) out += node
        }
        return out
    }

    /** The decoded path of an href (absolute URL or absolute path), without a trailing slash. */
    fun hrefPath(href: String): String {
        var path = href
        val scheme = href.indexOf("://")
        if (scheme >= 0) {
            val rest = href.substring(scheme + 3)
            val slash = rest.indexOf('/')
            path = if (slash >= 0) rest.substring(slash) else ""
        }
        path = path.split('?', '#').first()
        return ShareRules.decodePercent(path).trimEnd('/')
    }

    /**
     * A folder's entries from its `PROPFIND` answer: the folder itself is the response at the requested path (or,
     * when a proxy rewrote the prefix, the first response if it is a collection); entries are its direct children.
     */
    fun entries(xml: String, base: String, folder: String): List<ShareEntry> {
        val responses = parse(xml)
        val wanted = hrefPath(base) + folder.trimEnd('/')
        val paths = responses.map { hrefPath(it.href) }
        val me = paths.indexOfFirst { it.lowercase() == wanted.lowercase() }.takeIf { it >= 0 }
            ?: if (responses.firstOrNull()?.folder == true) 0 else null
        val own = (me?.let { paths[it] } ?: wanted).lowercase()
        val raw = responses.indices.filter { it != me }.mapNotNull { i ->
            val path = paths[i]
            val slash = path.lastIndexOf('/')
            if (slash < 0) return@mapNotNull null
            val name = path.substring(slash + 1)
            if (path.substring(0, slash).lowercase() != own || name.isEmpty()) return@mapNotNull null
            ShareRawEntry(name, responses[i].folder, responses[i].size)
        }
        return ShareRules.build(folder, raw)
    }
}
