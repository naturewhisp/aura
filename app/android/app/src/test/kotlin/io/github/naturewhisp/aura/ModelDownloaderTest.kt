package io.github.naturewhisp.aura

import java.io.File
import java.net.HttpURLConnection
import java.net.InetAddress
import java.net.ServerSocket
import java.net.Socket
import java.net.SocketException
import java.util.concurrent.CountDownLatch
import kotlin.concurrent.thread
import org.junit.After
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class ModelDownloaderTest {
    @get:Rule val folder = TemporaryFolder()

    private val content = ByteArray(3_000_000) { (it * 31 % 251).toByte() }
    private val ranges = java.util.Collections.synchronizedList(mutableListOf<String?>())
    private lateinit var server: ServerSocket
    private lateinit var store: ModelStore
    private lateinit var cache: File
    private var respond: (Reply, Int) -> Unit = { reply, _ -> serve(reply) }

    /** Una richiesta ricevuta e la sua risposta, senza dipendere da librerie esterne. */
    private class Reply(private val socket: Socket, val range: String?) {
        fun head(code: Int, length: Int, contentRange: String? = null) {
            val extra = contentRange?.let { "Content-Range: $it\r\n" } ?: ""
            write("HTTP/1.1 $code X\r\nContent-Length: $length\r\n${extra}Connection: close\r\n\r\n".toByteArray())
        }

        fun write(bytes: ByteArray, offset: Int = 0, count: Int = bytes.size) =
            socket.getOutputStream().write(bytes, offset, count)
    }

    @Before fun start() {
        server = ServerSocket(0, 50, InetAddress.getByName("127.0.0.1"))
        thread(isDaemon = true) {
            try {
                while (true) server.accept().use(::handle)
            } catch (_: SocketException) {
                // Server chiuso a fine test.
            }
        }
        cache = folder.newFolder("cache")
        store = store(digest(content.inputStream())!!)
    }

    @After fun stop() = server.close()

    private fun handle(socket: Socket) {
        val headers = socket.getInputStream().bufferedReader().lineSequence().takeWhile { it.isNotEmpty() }.toList()
        val range = headers.firstOrNull { it.startsWith("Range:") }?.substringAfter(": ")
        ranges += range
        try {
            respond(Reply(socket, range), ranges.size)
        } catch (_: SocketException) {
            // Il client ha chiuso prima della fine: è il caso dell'arresto.
        }
    }

    private fun store(sha256: String) = ModelStore(
        File(folder.root, "files"), cache,
        ModelSpec("http://127.0.0.1:${server.localPort}/model", "m.bin", content.size.toLong(), sha256),
    )

    /** Server corretto: rispetta Range; con [limit] chiude la connessione dopo quei byte. */
    private fun serve(reply: Reply, limit: Int = Int.MAX_VALUE) {
        val from = reply.range?.removePrefix("bytes=")?.removeSuffix("-")?.toInt()
        val start = from ?: 0
        val length = content.size - start
        reply.head(if (from == null) 200 else 206, length, from?.let { "bytes $it-${content.size - 1}/${content.size}" })
        reply.write(content, start, minOf(limit, length))
    }

    private fun downloader(
        target: ModelStore = store,
        freeBytes: () -> Long = { Long.MAX_VALUE },
        onBytes: (Long) -> Unit = {},
    ) = ModelDownloader(target, { it.openConnection() as HttpURLConnection }, onBytes, sleep = {}, freeBytes = freeBytes)

    private fun updateStore() = ModelStore(
        File(folder.root, "files"), cache, store.spec.copy(fileName = "a.apk", folder = ModelSpec.UPDATES),
    )

    private fun installed() = File(folder.root, "files/models/m.bin")

    private fun writePart(bytes: ByteArray) {
        store.prepare()
        store.part.writeBytes(bytes)
    }

    @Test fun `scarica, controlla e installa`() {
        assertTrue(downloader().run())
        assertArrayEquals(content, installed().readBytes())
        assertEquals(0, store.partBytes)
        ModelFile(installed(), store.spec.sizeBytes, store.spec.sha256).verify()
    }

    @Test fun `riprende dalla parte gia' scaricata`() {
        writePart(content.copyOf(1_000_000))
        assertTrue(downloader().run())
        assertEquals(listOf<String?>("bytes=1000000-"), ranges)
        assertArrayEquals(content, installed().readBytes())
    }

    @Test fun `connessione caduta, riprende da meta'`() {
        respond = { reply, attempt -> serve(reply, if (attempt == 1) 1_200_000 else Int.MAX_VALUE) }
        assertTrue(downloader().run())
        assertEquals(2, ranges.size)
        assertTrue(ranges[1]!!.startsWith("bytes="))
        assertArrayEquals(content, installed().readBytes())
    }

    @Test fun `errore temporaneo del server, ritenta`() {
        respond = { reply, attempt -> if (attempt < 3) reply.head(503, 0) else serve(reply) }
        assertTrue(downloader().run())
        assertEquals(3, ranges.size)
    }

    @Test fun `server che ignora Range, ricomincia senza duplicare`() {
        writePart(content.copyOf(1_000_000))
        respond = { reply, _ ->
            reply.head(200, content.size)
            reply.write(content)
        }
        assertTrue(downloader().run())
        assertArrayEquals(content, installed().readBytes())
    }

    @Test fun `file alterato, non installa e elimina la parte`() {
        val wrong = store("0".repeat(64))
        val error = assertThrows(EngineException::class.java) { downloader(wrong).run() }
        assertEquals(EngineException.MODEL_CORRUPT, error.code)
        assertFalse(installed().exists())
        assertEquals(0, wrong.partBytes)
    }

    @Test fun `file rifiutato dal server, conserva la parte`() {
        writePart(content.copyOf(10))
        respond = { reply, _ -> reply.head(404, 0) }
        val error = assertThrows(EngineException::class.java) { downloader().run() }
        assertEquals(EngineException.DOWNLOAD, error.code)
        assertEquals(10, store.partBytes)
    }

    @Test fun `dimensione diversa, si ferma subito`() {
        respond = { reply, _ ->
            reply.head(200, 5)
            reply.write(ByteArray(5))
        }
        val error = assertThrows(EngineException::class.java) { downloader().run() }
        assertEquals(EngineException.DOWNLOAD, error.code)
        assertEquals(1, ranges.size)
    }

    @Test fun `arresto, conserva la parte e poi completa`() {
        lateinit var first: ModelDownloader
        first = downloader(onBytes = { first.stop() })
        assertFalse(first.run())
        assertTrue(store.partBytes in 1 until content.size)
        assertFalse(installed().exists())
        assertTrue(downloader().run())
        assertArrayEquals(content, installed().readBytes())
    }

    @Test fun `scarica nella cartella updates`() {
        val spec = store.spec.copy(fileName = "a.apk", folder = ModelSpec.UPDATES)
        assertTrue(downloader(ModelStore(File(folder.root, "files"), cache, spec)).run())
        assertArrayEquals(content, File(folder.root, "files/updates/a.apk").readBytes())
        assertFalse(installed().parentFile!!.exists())
    }

    @Test fun `il modello ferma l'aggiornamento, che poi riprende da meta'`() {
        val spec = store.spec.copy(fileName = "a.apk", folder = ModelSpec.UPDATES)
        val update = ModelStore(File(folder.root, "files"), cache, spec)
        val transfers = Transfers()
        val first = transfers.startJob(spec, 0)!!
        val task = downloader(update, onBytes = {
            first.progress(it)
            transfers.claim(store.spec, 0)
        })
        first.onStop = task::stop
        assertEquals(false, transfers.writing(first) { task.run() })
        first.enter(TransferPhase.IDLE)
        assertEquals("m.bin", transfers.state(ModelSpec.MODELS).fileName)
        val kept = update.partBytes
        assertTrue(kept in 1 until content.size)
        assertTrue(downloader(update).run())
        assertEquals("bytes=$kept-", ranges.last())
        assertTrue(update.isPresent)
    }

    @Test fun `spazio finito, la parte di un aggiornamento si elimina e quella di un modello resta`() {
        respond = { reply, _ -> serve(reply, 1_200_000) }
        val update = updateStore()
        for (target in listOf(store, update)) {
            // Lo spazio c'è all'inizio e finisce mentre si scrive.
            val free = { if (target.partBytes == 0L) Long.MAX_VALUE else 1_000 }
            val error = assertThrows(EngineException::class.java) { downloader(target, free).run() }
            assertEquals(EngineException.NO_SPACE, error.code)
        }
        assertEquals(2, ranges.size)
        assertTrue(store.partBytes > 0)
        assertFalse(update.part.exists())
    }

    @Test fun `aggiornamento che non ci sta, non scrive nulla`() {
        // Basterebbe per il file, non per la copia di Android.
        val free = content.size + 500_000_000L
        val error = assertThrows(EngineException::class.java) { downloader(updateStore(), { free }).run() }
        assertEquals(EngineException.NO_SPACE, error.code)
        assertEquals(0, ranges.size)
        assertTrue(downloader(updateStore(), { free + content.size }).run())
        // Il modello ha già il suo controllo nell'interfaccia.
        assertTrue(downloader(freeBytes = { free }).run())
    }

    @Test fun `lo spazio libero si legge anche se la cartella non c'è ancora`() {
        assertFalse(File(folder.root, "files").resolve("models").exists())
        folder.root.resolve("files").mkdirs()
        assertTrue(store.freeBytes > 0)
    }

    @Test fun `accetta solo nomi semplici nelle due cartelle previste`() {
        for (bad in listOf("", ".", "..", "../a", "a/b", "a\\b", "a..b")) {
            assertThrows(bad, IllegalArgumentException::class.java) { ModelSpec("", bad, 1, "") }
        }
        for (bad in listOf("", "altro", "../updates", "models/x")) {
            assertThrows(bad, IllegalArgumentException::class.java) { ModelSpec("", "a", 1, "", bad) }
        }
    }

    @Test fun `importazione, sostituisce la parte e pulisce la vecchia cache`() {
        writePart(content.copyOf(10))
        val stale = File(cache, "m.bin_1_2_cache.bin").apply { writeText("x") }
        val other = File(cache, "altro.bin").apply { writeText("x") }
        store.import(content.inputStream())
        assertTrue(store.isPresent)
        assertEquals(0, store.partBytes)
        assertFalse(stale.exists())
        assertTrue(other.exists())
    }

    @Test fun `importazione di un altro file, lascia tutto com'era`() {
        store.import(content.inputStream())
        for (bad in listOf(ByteArray(content.size), ByteArray(5), ByteArray(content.size + 1))) {
            val error = assertThrows(EngineException::class.java) { store.import(bad.inputStream()) }
            assertEquals(EngineException.MODEL_CORRUPT, error.code)
        }
        assertArrayEquals(content, installed().readBytes())
        assertEquals(setOf("m.bin", "m.bin.verified"), installed().parentFile!!.list()!!.toSet())
    }

    @Test fun `la copia interrotta di un'importazione si elimina, il resto no`() {
        ModelTransfer.deleteOrphanImports(File(folder.root, "files"))
        writePart(content.copyOf(10))
        val orphan = File(installed().path + ".import").apply { writeText("x") }
        installed().writeText("x")
        val update = File(folder.root, "files/updates/a.import").apply { parentFile!!.mkdirs() }.apply { writeText("x") }
        ModelTransfer.deleteOrphanImports(File(folder.root, "files"))
        ModelTransfer.queue.submit {}.get()
        assertFalse(orphan.exists())
        assertTrue(installed().exists())
        assertEquals(10, store.partBytes)
        assertTrue(update.exists())
    }

    @Test fun `la pulizia non tocca un'importazione in corso né una in arrivo`() {
        val files = File(folder.root, "files")
        val started = CountDownLatch(1)
        val resume = CountDownLatch(1)
        val source = object : java.io.FilterInputStream(content.inputStream()) {
            override fun read(b: ByteArray, off: Int, len: Int): Int {
                started.countDown()
                resume.await()
                return super.read(b, off, len)
            }
        }
        val running = ModelTransfer.queue.submit { store.import(source) }
        started.await()
        ModelTransfer.deleteOrphanImports(files)
        val next = ModelTransfer.queue.submit { store.import(content.inputStream()) }
        assertTrue(File(installed().path + ".import").exists())
        resume.countDown()
        running.get()
        next.get()
        assertTrue(store.isPresent)
        assertEquals(setOf("m.bin", "m.bin.verified"), installed().parentFile!!.list()!!.toSet())
    }

    @Test fun `eliminazione completa`() {
        store.import(content.inputStream())
        writePart(content.copyOf(10))
        store.deleteAll()
        assertEquals(0, installed().parentFile!!.list()!!.size)
    }
}
