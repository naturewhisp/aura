package io.github.naturewhisp.aura

import java.io.File
import java.util.concurrent.CountDownLatch
import kotlin.concurrent.thread
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class ModelTransferTest {
    @get:Rule val folder = TemporaryFolder()

    private val transfers = Transfers()
    private val model = ModelSpec("", "m.bin", 100, "")
    private val update = ModelSpec("", "a.apk", 100, "", ModelSpec.UPDATES)
    private val newer = update.copy(fileName = "b.apk")

    private val modelState get() = transfers.state(ModelSpec.MODELS)
    private val updateState get() = transfers.state(ModelSpec.UPDATES)

    private fun updateFiles(vararg names: String) = File(folder.root, "updates").apply {
        mkdirs()
        names.forEach { File(this, it).writeText("x") }
    }

    private fun remaining() = File(folder.root, "updates").list()!!.toSet()

    private fun discard(keep: String?) {
        transfers.cancel { it.folder == ModelSpec.UPDATES && it.fileName != keep }
        transfers.discardUpdates(folder.root, keep)
    }

    @Test fun `le scritture tardive del lavoro sostituito non toccano il nuovo`() {
        var stopped = 0
        val old = transfers.claim(update, 0).apply { onStop = { stopped++ } }
        old.enter(TransferPhase.DOWNLOADING, 10)
        val next = transfers.claim(newer, 5)
        assertEquals(1, stopped)
        assertFalse(old.progress(20))
        old.enter(TransferPhase.VERIFYING)
        old.fail(EngineException(EngineException.MODEL_CORRUPT, ""))
        assertEquals(TransferState(TransferPhase.IDLE, "b.apk", 5), updateState)
        assertTrue(next.progress(6))
        assertEquals(6L, updateState.bytes)
    }

    @Test fun `modello e aggiornamento hanno stati separati`() {
        transfers.claim(model, 0).fail(EngineException(EngineException.NO_SPACE, ""))
        transfers.claim(update, 0).enter(TransferPhase.DOWNLOADING, 7)
        assertEquals(TransferState(TransferPhase.FAILED, "m.bin", 0, EngineException.NO_SPACE), modelState)
        assertEquals(TransferState(TransferPhase.DOWNLOADING, "a.apk", 7), updateState)
        assertEquals(update, transfers.active)
        transfers.claim(model, 0).enter(TransferPhase.DOWNLOADING)
        assertEquals(TransferPhase.IDLE, updateState.phase)
        assertEquals(model, transfers.active)
    }

    @Test fun `un modello è in corso mentre scarica, si controlla o si importa, non mentre aspetta la rete`() {
        val job = transfers.startJob(model, 0)!!
        assertFalse(transfers.isModelActive)
        for (phase in listOf(TransferPhase.DOWNLOADING, TransferPhase.VERIFYING, TransferPhase.IMPORTING)) {
            job.enter(phase)
            assertTrue("$phase", transfers.isModelActive)
        }
        // Fermato da Android: riparte da solo quando torna la rete.
        job.enter(TransferPhase.IDLE)
        assertFalse(transfers.isModelActive)
        job.fail(EngineException(EngineException.DOWNLOAD, ""))
        assertFalse(transfers.isModelActive)
        transfers.claim(update, 0).enter(TransferPhase.DOWNLOADING)
        assertFalse(transfers.isModelActive)
    }

    @Test fun `annullare libera subito il posto, senza toccare gli altri`() {
        val running = transfers.claim(update, 0)
        running.enter(TransferPhase.DOWNLOADING, 7)
        transfers.cancel { it.folder == ModelSpec.MODELS }
        assertFalse(running.isStopped)
        transfers.cancel { it.folder == ModelSpec.UPDATES }
        assertTrue(running.isStopped)
        assertNull(transfers.active)
        running.enter(TransferPhase.VERIFYING)
        assertEquals(TransferPhase.IDLE, updateState.phase)
    }

    @Test fun `annullare i download non ferma un'importazione`() {
        val importing = transfers.claim(model, 0, TransferPhase.IMPORTING)
        transfers.cancel { true }
        assertFalse(importing.isStopped)
        assertEquals(model, transfers.active)
        // Un lavoro annullato che parte in ritardo non le toglie lo stato.
        assertNull(transfers.startJob(model, 0))
        assertTrue(importing.progress(3))
    }

    @Test fun `un lavoro sostituito o annullato non riparte, uno fermato da Android sì`() {
        assertNotNull(transfers.startJob(update, 0))
        transfers.claim(model, 0)
        assertNull(transfers.startJob(update, 0))
        val job = transfers.startJob(model, 0)!!
        job.stop()
        job.enter(TransferPhase.IDLE)
        assertNotNull(transfers.startJob(model, 0))
        transfers.cancel { true }
        assertNull(transfers.startJob(model, 0))
    }

    @Test fun `un lavoro fermato prima di iniziare non scrive`() {
        val job = transfers.startJob(update, 0)!!
        job.stop()
        assertNull(transfers.writing(job) { true })
    }

    @Test fun `sa se la coda è occupata da un aggiornamento ancora valido`() {
        val job = transfers.startJob(update, 0)!!
        transfers.writing(job) {
            assertTrue(transfers.isUpdateWriting)
            job.stop()
            assertFalse(transfers.isUpdateWriting)
        }
        assertFalse(transfers.isUpdateWriting)
    }

    @Test fun `scartare conserva solo il file indicato e la sua parte`() {
        val outside = folder.newFolder("models").resolve("m.bin").apply { writeText("x") }
        File(updateFiles("a.apk", "a.apk.part", "a.apk.verified", "b.apk", "b.apk.part", "altro"), "sub/x")
            .apply { parentFile!!.mkdirs() }.writeText("x")
        discard("b.apk")
        assertEquals(setOf("b.apk", "b.apk.part"), remaining())
        discard(null)
        assertEquals(emptySet<String>(), remaining())
        assertTrue(outside.exists())
    }

    @Test fun `scartare senza cartella non fa nulla`() = discard(null)

    @Test fun `scartare non tocca il segnaposto di un'installazione`() {
        updateFiles("a.apk", UpdateMarker.NAME)
        discard(null)
        assertEquals(setOf(UpdateMarker.NAME), remaining())
    }

    @Test fun `scartare un file dimentica il suo download fallito, conservarlo no`() {
        transfers.claim(update, 0).fail(EngineException(EngineException.DOWNLOAD, ""))
        discard("a.apk")
        assertEquals(TransferPhase.FAILED, updateState.phase)
        discard("b.apk")
        assertEquals(TransferState(), updateState)
    }

    @Test fun `annullare dimentica il download fallito di un aggiornamento, non quello di un modello`() {
        transfers.claim(update, 0).fail(EngineException(EngineException.DOWNLOAD, ""))
        transfers.cancel { it.isUpdate }
        assertEquals(TransferState(), updateState)
        transfers.claim(model, 0).fail(EngineException(EngineException.DOWNLOAD, ""))
        transfers.cancel { true }
        assertEquals(TransferPhase.FAILED, modelState.phase)
    }

    @Test fun `scartare non dimentica un download chiesto nel frattempo`() {
        transfers.claim(update, 0).fail(EngineException(EngineException.DOWNLOAD, ""))
        transfers.cancel { it.isUpdate }
        transfers.claim(newer, 5).enter(TransferPhase.DOWNLOADING)
        transfers.discardUpdates(folder.root, null)
        assertEquals(TransferState(TransferPhase.DOWNLOADING, "b.apk", 5), updateState)
    }

    @Test fun `scartare toglie anche l'ultimo file scaricato`() {
        updateFiles("a.apk")
        val job = transfers.startJob(update, 0)!!
        transfers.writing(job) {}
        job.enter(TransferPhase.IDLE)
        discard("b.apk")
        assertEquals(emptySet<String>(), remaining())
    }

    @Test fun `scartare aspetta che il lavoro fermato chiuda il file`() {
        val dir = updateFiles("a.apk.part")
        val job = transfers.startJob(update, 0)!!
        val writing = CountDownLatch(1)
        val discarding = CountDownLatch(1)
        lateinit var discard: Thread
        val writer = thread {
            transfers.writing(job) {
                writing.countDown()
                discarding.await()
                while (discard.state != Thread.State.WAITING && discard.state != Thread.State.TERMINATED) Thread.yield()
                // Ultima scrittura prima di accorgersi dell'arresto.
                File(dir, "a.apk").writeText("x")
            }
        }
        writing.await()
        discard = thread { discard(null) }
        discarding.countDown()
        writer.join()
        discard.join()
        assertTrue(job.isStopped)
        assertEquals(emptySet<String>(), remaining())
    }

    @Test fun `scartare non aspetta e non ferma il download da conservare`() {
        updateFiles("a.apk", "b.apk.part")
        val job = transfers.startJob(newer, 0)!!
        transfers.writing(job) {
            discard("b.apk")
            assertFalse(job.isStopped)
        }
        assertEquals(setOf("b.apk.part"), remaining())
    }

    @Test fun `scartare non tocca un download chiesto dopo`() {
        updateFiles("a.apk", "b.apk.part")
        transfers.cancel { it.folder == ModelSpec.UPDATES }
        transfers.claim(newer, 0)
        transfers.discardUpdates(folder.root, null)
        assertEquals(setOf("b.apk.part"), remaining())
    }
}
