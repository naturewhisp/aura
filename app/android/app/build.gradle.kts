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

    buildTypes {
        release {
            // Firma di sviluppo: la chiave di rilascio arriva con la tappa A5.
            signingConfig = signingConfigs.getByName("debug")
        }
    }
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
    implementation("com.google.mlkit:genai-prompt:1.0.0")
    testImplementation("junit:junit:4.13.2")
}
