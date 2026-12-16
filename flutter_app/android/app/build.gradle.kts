import java.util.Properties

plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Release signing: android/key.properties (not in git) with storeFile,
// storePassword, keyAlias and keyPassword. Without it a release build is
// signed with the debug key, which is fine for trying it but not for a store.
val keystoreProperties = Properties().apply {
    val file = rootProject.file("key.properties")
    if (file.exists()) file.inputStream().use { load(it) }
}
val hasReleaseKey = keystoreProperties.containsKey("storeFile")

android {
    namespace = "com.example.flutter_app"
    compileSdk = flutter.compileSdkVersion
    // Pinned to an NDK that is installed locally and in CI (see README).
    ndkVersion = "29.0.13846066"

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_11
        targetCompatibility = JavaVersion.VERSION_11
    }

    kotlinOptions {
        jvmTarget = JavaVersion.VERSION_11.toString()
    }

    buildFeatures {
        // Lets CMake find the Oboe AAR as a native package (find_package(oboe)).
        prefab = true
    }

    defaultConfig {
        // TODO: pick the final application ID before the first store release.
        applicationId = "com.example.flutter_app"
        minSdk = 26
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName

        ndk {
            // 32-bit x86 is left out: Flutter no longer ships engine binaries for it,
            // and with a native build Gradle fails trying to resolve them.
            abiFilters += listOf("arm64-v8a", "armeabi-v7a", "x86_64")
        }

        externalNativeBuild {
            cmake {
                // Oboe's prefab package requires the shared C++ runtime.
                arguments += "-DANDROID_STL=c++_shared"
            }
        }
    }

    // The native audio core lives outside the Flutter project, in /native_audio.
    externalNativeBuild {
        cmake {
            path = file("../../../native_audio/CMakeLists.txt")
            version = "3.22.1"
        }
    }

    signingConfigs {
        if (hasReleaseKey) {
            create("release") {
                storeFile = file(keystoreProperties.getProperty("storeFile"))
                storePassword = keystoreProperties.getProperty("storePassword")
                keyAlias = keystoreProperties.getProperty("keyAlias")
                keyPassword = keystoreProperties.getProperty("keyPassword")
            }
        }
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.getByName(if (hasReleaseKey) "release" else "debug")
        }
    }
}

dependencies {
    implementation("com.google.oboe:oboe:1.10.0")
}

flutter {
    source = "../.."
}

// Flutter still lists 32-bit x86 as a debug target, but publishes no profile or
// release engine for it. A native (CMake) build makes Gradle resolve every
// variant's classpath, so those missing artifacts would fail even a debug build.
configurations.configureEach {
    withDependencies {
        removeIf { it.group == "io.flutter" && (it.name == "x86_profile" || it.name == "x86_release") }
    }
}
