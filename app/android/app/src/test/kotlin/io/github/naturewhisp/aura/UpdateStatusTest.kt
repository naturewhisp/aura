package io.github.naturewhisp.aura

import org.junit.Assert.assertEquals
import org.junit.Test

class UpdateStatusTest {
    private fun status(
        install: UpdateInstallState.Phase = UpdateInstallState.Phase.IDLE,
        installFile: String? = "a.apk",
        installError: String? = null,
        download: TransferState = TransferState(),
        isScheduled: Boolean = false,
        isReady: Boolean = false,
        savedBytes: Long = 40,
    ) = updateStatus("a.apk", install, installFile, installError, download, isScheduled, isReady, savedBytes)

    private fun expected(phase: String, bytes: Long = 40, error: String? = null) =
        mapOf("phase" to phase, "bytes" to bytes, "error" to error)

    private fun transfer(phase: TransferPhase, file: String = "a.apk", error: String? = null) =
        TransferState(phase, file, 70, error)

    @Test fun `segue il download del file richiesto`() {
        assertEquals(expected("idle"), status())
        assertEquals(expected("waiting"), status(isScheduled = true))
        assertEquals(expected("downloading", 70), status(download = transfer(TransferPhase.DOWNLOADING), isScheduled = true))
        assertEquals(expected("verifying", 70), status(download = transfer(TransferPhase.VERIFYING), isScheduled = true))
        assertEquals(expected("failed", 40, "noSpace"), status(download = transfer(TransferPhase.FAILED, error = "noSpace")))
        // Il lavoro resta in elenco per un attimo dopo la fine.
        assertEquals(expected("ready"), status(download = transfer(TransferPhase.IDLE), isScheduled = true, isReady = true))
    }

    @Test fun `non mostra mai lo stato di un altro pacchetto`() {
        val other = transfer(TransferPhase.FAILED, "b.apk", "download")
        assertEquals(expected("idle"), status(download = other))
        assertEquals(expected("idle"), status(download = transfer(TransferPhase.DOWNLOADING, "b.apk")))
        for (phase in UpdateInstallState.Phase.entries) {
            assertEquals(expected("ready"), status(phase, "b.apk", "declined", isReady = true))
        }
    }

    @Test fun `l'installazione in corso vince sul file pronto`() {
        assertEquals(expected("installing"), status(UpdateInstallState.Phase.INSTALLING, isReady = true))
        assertEquals(expected("needsConfirmation"), status(UpdateInstallState.Phase.NEEDS_CONFIRMATION, isReady = true))
    }

    @Test fun `un'installazione fallita vince sul file pronto finché non si riprova`() {
        assertEquals(
            expected("failed", error = "declined"),
            status(UpdateInstallState.Phase.FAILED, installError = "declined", isReady = true),
        )
        assertEquals(expected("ready"), status(isReady = true))
    }
}
