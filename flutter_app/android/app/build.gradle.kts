plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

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

    buildTypes {
        release {
            // TODO: Add your own signing config for the release build.
            // Signing with the debug keys for now, so `flutter run --release` works.
            signingConfig = signingConfigs.getByName("debug")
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
