package com.local.mirror

import org.json.JSONObject
import java.io.BufferedInputStream
import java.net.ServerSocket
import java.net.Socket
import java.net.URLDecoder
import java.util.concurrent.Executors

class Request(
    val method: String, val path: String, val query: Map<String, String>,
    val headers: Map<String, String>, val body: String
)

class Response(val status: Int, val body: String)

/** Minimal HTTP/1.1 server. One request per connection. */
class HttpServer(private val port: Int, private val handler: (Request) -> Response) {
    private var server: ServerSocket? = null
    private val pool = Executors.newFixedThreadPool(8)
    val boundPort: Int get() = server?.localPort ?: -1

    fun start() {
        val s = try { ServerSocket(port) } catch (e: Exception) { ServerSocket(0) }
        server = s
        Thread {
            while (!s.isClosed) {
                try {
                    val c = s.accept()
                    pool.execute {
                        // A Mac closing a waiting request must never take the whole app down.
                        try { serve(c) } catch (_: Throwable) {}
                    }
                } catch (_: Exception) {}
            }
        }.start()
    }

    fun stop() {
        try { server?.close() } catch (_: Exception) {}
        pool.shutdownNow()
    }

    private fun readLine(input: BufferedInputStream): String? {
        val sb = StringBuilder()
        while (true) {
            val b = input.read()
            if (b < 0) return if (sb.isEmpty()) null else sb.toString()
            if (b == '\n'.code) break
            if (b != '\r'.code) sb.append(b.toChar())
            if (sb.length > 8192) return null
        }
        return sb.toString()
    }

    private fun decode(s: String) = try { URLDecoder.decode(s, "UTF-8") } catch (_: Exception) { s }

    private fun serve(c: Socket) {
        c.use { sock ->
            sock.soTimeout = 40000
            val input = BufferedInputStream(sock.getInputStream())
            val reqLine = readLine(input) ?: return
            val parts = reqLine.split(" ")
            if (parts.size < 2) return
            val headers = mutableMapOf<String, String>()
            while (true) {
                val l = readLine(input) ?: break
                if (l.isEmpty()) break
                val i = l.indexOf(':')
                if (i > 0) headers[l.substring(0, i).trim().lowercase()] = l.substring(i + 1).trim()
            }
            val len = headers["content-length"]?.toIntOrNull() ?: 0
            val buf = ByteArray(minOf(len, 1_000_000))
            var read = 0
            while (read < buf.size) {
                val n = input.read(buf, read, buf.size - read)
                if (n < 0) break
                read += n
            }
            val target = parts[1]
            val qi = target.indexOf('?')
            val path = if (qi >= 0) target.substring(0, qi) else target
            val query = mutableMapOf<String, String>()
            if (qi >= 0) target.substring(qi + 1).split("&").forEach {
                val kv = it.split("=", limit = 2)
                if (kv[0].isNotEmpty()) query[decode(kv[0])] = decode(kv.getOrElse(1) { "" })
            }
            val resp = try {
                handler(Request(parts[0], path, query, headers, String(buf, 0, read, Charsets.UTF_8)))
            } catch (e: Exception) {
                Response(500, JSONObject().put("error", e.message ?: "error").toString())
            }
            val bytes = resp.body.toByteArray(Charsets.UTF_8)
            val out = sock.getOutputStream()
            out.write(
                ("HTTP/1.1 ${resp.status} OK\r\nContent-Type: application/json; charset=utf-8\r\n" +
                    "Content-Length: ${bytes.size}\r\nConnection: close\r\n\r\n").toByteArray()
            )
            out.write(bytes)
            out.flush()
        }
    }
}
