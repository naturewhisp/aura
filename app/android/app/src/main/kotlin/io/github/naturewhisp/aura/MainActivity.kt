package io.github.naturewhisp.aura

import android.app.NotificationManager
import android.content.Intent
import android.os.PowerManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File

/** Collega Flutter ai modelli tramite il canale `aura/llm`. */
class MainActivity : FlutterActivity() {
    private val models = ModelChannel(this)
    private var app: MethodChannel? = null
    private val thermalListener = PowerManager.OnThermalStatusChangedListener { app?.invokeMethod("thermalStatus", it) }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        ModelTransfer.deleteOrphanImports(filesDir)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "aura/model").setMethodCallHandler(models)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "aura/update")
            .setMethodCallHandler(UpdateChannel(this))
        app = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "aura/app").apply {
            setMethodCallHandler { call, result ->
                if (call.method == "moveToBackground") result.success(moveTaskToBack(true)) else result.notImplemented()
            }
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "aura/llm").setMethodCallHandler { call, result ->
            when (call.method) {
                "dataDir" -> result.success(filesDir.path)
                "voiceStyle" -> run(call, result) { voiceStyle().path }
                "load" -> run(call, result) {
                    load(
                        call.argument<String>("modelPath")!!,
                        call.argument<Number>("sizeBytes")!!.toLong(),
                        call.argument<String>("sha256")!!,
                    )
                }
                "loadNanoOnly" -> run(call, result) { loadNanoOnly() }
                "cancel" -> {
                    InferenceEngine.get(this).cancel()
                    result.success(null)
                }
                "generate" -> {
                    // Preso subito, non quando la richiesta esce dalla coda.
                    val ticket = InferenceEngine.get(this).ticket()
                    run(call, result) {
                        generate(
                            ticket,
                            call.argument<String>("modelId")!!,
                            call.argument<List<Map<String, String>>>("messages")!!.map {
                                ChatMessage(it.getValue("role"), it.getValue("content"))
                            },
                            call.argument<Double>("temperature")!!,
                            call.argument<Int>("maxTokens")!!,
                        )
                    }
                }
                "unload" -> run(call, result) { unload() }
                else -> result.notImplemented()
            }
        }
    }

    /** Timbro di PANOPTICON (Kokoro, Apache 2.0): sta nell'APK, ma il motore vuole un file. */
    private fun voiceStyle(): File {
        val bytes = assets.open("speech/$VOICE_STYLE").use { it.readBytes() }
        val file = File(File(filesDir, "speech").apply { mkdirs() }, VOICE_STYLE)
        if (file.length() != bytes.size.toLong()) file.writeBytes(bytes)
        return file
    }

    /** Qui e non solo all'avvio: il primo valore arriva subito dopo la registrazione. */
    override fun onStart() {
        super.onStart()
        getSystemService(PowerManager::class.java).addThermalStatusListener(mainExecutor, thermalListener)
        InferenceEngine.get(this).onForeground()
    }

    override fun onResume() {
        super.onResume()
        isInForeground = true
        UpdateInstallState.onConfirmation = ::showInstallConfirmation
        showInstallConfirmation()
        // L'app è già aperta: l'avviso dell'aggiornamento non serve più.
        UpdateMarker(filesDir).clearIfIdle()
        getSystemService(NotificationManager::class.java).cancel(AppNotifications.UPDATED)
    }

    override fun onPause() {
        isInForeground = false
        UpdateInstallState.onConfirmation = null
        super.onPause()
    }

    /** La conferma dell'aggiornamento si apre solo con l'app in primo piano. */
    private fun showInstallConfirmation() {
        val confirmation = UpdateInstallState.takeConfirmation() ?: return
        runCatching { startActivity(confirmation) }.onFailure {
            // Senza finestra non arriverà mai un esito: si chiude qui per poter riprovare.
            UpdateInstaller(this).run {
                fail("installFailed")
                abandonStale()
            }
        }
    }

    override fun onStop() {
        getSystemService(PowerManager::class.java).removeThermalStatusListener(thermalListener)
        super.onStop()
    }

    override fun onDestroy() {
        if (isFinishing) InferenceEngine.get(this).cancel()
        super.onDestroy()
    }

    @Deprecated("Serve a ricevere il file scelto: FlutterActivity non offre ancora l'alternativa.")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        @Suppress("DEPRECATION")
        super.onActivityResult(requestCode, resultCode, data)
        models.onActivityResult(requestCode, resultCode, data)
    }

    internal fun run(call: MethodCall, result: MethodChannel.Result, block: InferenceEngine.() -> Any?) {
        InferenceEngine.get(this).submit(call.method, onResult = { outcome: Result<Any?> ->
            runOnUiThread {
                outcome.fold({ result.success(if (it is Unit) null else it) }) { error ->
                    val known = error as? EngineException
                    result.error(
                        known?.code ?: EngineException.ENGINE,
                        known?.message ?: "Errore interno del motore.",
                        null,
                    )
                }
            }
        }, block)
    }

    companion object {
        private const val VOICE_STYLE = "im_nicola.bin"

        @Volatile var isInForeground = false
            private set
    }
}
