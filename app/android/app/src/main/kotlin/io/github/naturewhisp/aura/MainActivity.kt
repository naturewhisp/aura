package io.github.naturewhisp.aura

import android.content.Intent
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/** Collega Flutter ai modelli tramite il canale `aura/llm`. */
class MainActivity : FlutterActivity() {
    private val models = ModelChannel(this)

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "aura/model").setMethodCallHandler(models)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "aura/app").setMethodCallHandler { call, result ->
            if (call.method == "moveToBackground") result.success(moveTaskToBack(true)) else result.notImplemented()
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "aura/llm").setMethodCallHandler { call, result ->
            when (call.method) {
                "dataDir" -> result.success(filesDir.path)
                "load" -> run(call, result) {
                    load(
                        call.argument<String>("modelPath")!!,
                        call.argument<Number>("sizeBytes")!!.toLong(),
                        call.argument<String>("sha256")!!,
                    )
                }
                "loadNanoOnly" -> run(call, result) { loadNanoOnly() }
                "generate" -> run(call, result) {
                    generate(
                        call.argument<String>("modelId")!!,
                        call.argument<List<Map<String, String>>>("messages")!!.map {
                            ChatMessage(it.getValue("role"), it.getValue("content"))
                        },
                        call.argument<Double>("temperature")!!,
                        call.argument<Int>("maxTokens")!!,
                    )
                }
                "unload" -> run(call, result) { unload() }
                else -> result.notImplemented()
            }
        }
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
}
