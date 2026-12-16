plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
    // Il plugin di Flutter va applicato dopo quelli di Android e Kotlin.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "io.github.naturewhisp.aura"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "io.github.naturewhisp.aura"
        // Android 14: serve al download del modello avviato dall'utente.
        minSdk = 34
        targetSdk = flutter.targetSdkVersion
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
val copyLicenses by tasks.registering(Sync::class) {
    into(layout.buildDirectory.dir("generated/aura_licenses"))
    into("flutter_assets/licenses") {
        from("../../../distribution/THIRD_PARTY_NOTICES.txt", "../../../distribution/licenses")
        from(provider { zipTree(licenseSources.singleFile) }) {
            include("LICENSE", "THIRD_PARTY_NOTICE.txt")
            rename { "LiteRT-LM-${it.removeSuffix(".txt")}.txt" }
        }
    }
}
android.sourceSets.getByName("main").assets.srcDir(layout.buildDirectory.dir("generated/aura_licenses"))
tasks.named("preBuild") { dependsOn(copyLicenses) }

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
