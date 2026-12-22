package io.github.naturewhisp.aura

import org.junit.Assert.assertEquals
import org.junit.Test

class DownloadConflictTest {
    private fun decide(currentFile: String?, currentFolder: String?, file: String, folder: String) =
        decideDownload(currentFile, currentFolder, ModelSpec("http://127.0.0.1/", file, 1, "", folder))

    @Test fun `nessun lavoro in corso`() {
        assertEquals(DownloadDecision.START, decide(null, null, "m.bin", "models"))
        assertEquals(DownloadDecision.START, decide(null, null, "a.apk", "updates"))
    }

    @Test fun `stesso file già in corso`() {
        assertEquals(DownloadDecision.ALREADY_RUNNING, decide("m.bin", "models", "m.bin", "models"))
        assertEquals(DownloadDecision.ALREADY_RUNNING, decide("a.apk", "updates", "a.apk", "updates"))
    }

    @Test fun `il modello prende il posto dell'aggiornamento`() {
        assertEquals(DownloadDecision.REPLACE, decide("a.apk", "updates", "m.bin", "models"))
        // Lo stesso nome in un'altra cartella è un altro file.
        assertEquals(DownloadDecision.REPLACE, decide("a", "updates", "a", "models"))
    }

    @Test fun `l'aggiornamento aspetta il modello`() {
        assertEquals(DownloadDecision.BUSY, decide("m.bin", "models", "a.apk", "updates"))
        assertEquals(DownloadDecision.BUSY, decide("a", "models", "a", "updates"))
    }

    @Test fun `un aggiornamento più nuovo sostituisce il precedente`() {
        assertEquals(DownloadDecision.REPLACE, decide("a.apk", "updates", "b.apk", "updates"))
    }

    @Test fun `la voce aspetta il modello`() {
        assertEquals(DownloadDecision.BUSY, decide("m.bin", "models", "voce.onnx", "models"))
    }
}
