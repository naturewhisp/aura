import javax.inject.Inject

plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
    // Il plugin di Flutter va applicato dopo quelli di Android e Kotlin.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "io.github.naturewhisp.aura"
    // Android 17: il Flutter in uso propone ancora 36.
    compileSdk = 37
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "io.github.naturewhisp.aura"
        // Android 14: serve al download del modello avviato dall'utente.
        minSdk = 34
        targetSdk = 37
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        ndk { abiFilters += "arm64-v8a" }
    }

    // Il gioco è solo arm64, ma Flutter aggiunge le altre architetture delle librerie.
    packaging { jniLibs { excludes += listOf("lib/armeabi-v7a/**", "lib/x86_64/**") } }

    buildTypes {
        release {
            // Firma provvisoria: quella vera la mette tool/android/sign_release_apk.ps1,
            // così Gradle e i suoi plugin non vedono mai la chiave.
            signingConfig = signingConfigs.getByName("debug")
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
        }
    }
}

// Licenze leggibili nell'app: quelle del repository e quelle dentro la libreria LiteRT-LM.
val licenseSources: Configuration by configurations.creating { isTransitive = false }
val copyLicenses by tasks.registering(CopyLicenses::class) {
    notices.from("../../../distribution/THIRD_PARTY_NOTICES.txt", "../../../distribution/licenses")
    liteRtLm.from(licenseSources)
}
androidComponents.onVariants { variant ->
    variant.sources.assets?.addGeneratedSourceDirectory(copyLicenses, CopyLicenses::output)
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}

dependencies {
    implementation("com.google.ai.edge.litertlm:litertlm-android:0.20.1")
    licenseSources("com.google.ai.edge.litertlm:litertlm-android:0.20.1@aar")
    implementation("com.google.mlkit:genai-prompt:1.0.0")
    // Voce di PANOPTICON: si usa solo la libreria nativa, chiamata da Dart.
    implementation("com.microsoft.onnxruntime:onnxruntime-android:1.32.0")
    testImplementation("junit:junit:4.13.2")
}

/** Riunisce le licenze in una cartella che Gradle aggiunge alle risorse dell'app. */
abstract class CopyLicenses @Inject constructor(
    private val files: FileSystemOperations,
    private val archives: ArchiveOperations,
) : DefaultTask() {
    @get:InputFiles
    @get:PathSensitive(PathSensitivity.RELATIVE)
    abstract val notices: ConfigurableFileCollection

    @get:InputFiles
    @get:PathSensitive(PathSensitivity.NONE)
    abstract val liteRtLm: ConfigurableFileCollection

    @get:OutputDirectory
    abstract val output: DirectoryProperty

    @TaskAction
    fun copy() {
        files.sync {
            into(output)
            into("flutter_assets/licenses") {
                from(notices)
                from(archives.zipTree(liteRtLm.singleFile)) {
                    include("LICENSE", "THIRD_PARTY_NOTICE.txt")
                    rename { "LiteRT-LM-${it.removeSuffix(".txt")}.txt" }
                }
            }
        }
    }
}
