# Reco native audio core (Android only). Built by Gradle via externalNativeBuild;
# see flutter_app/android/app/build.gradle.kts. Do not build this by hand.
cmake_minimum_required(VERSION 3.22.1)
project(reco_audio LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

# Oboe comes from the Gradle dependency com.google.oboe:oboe as a prefab package.
find_package(oboe REQUIRED CONFIG)

add_library(reco_audio SHARED
    src/reco_audio.cpp
    src/engine.cpp
    src/player.cpp
    src/wav_writer.cpp
)

target_include_directories(reco_audio PRIVATE include src)
target_compile_options(reco_audio PRIVATE -Wall -Wextra -O2)
target_link_libraries(reco_audio PRIVATE oboe::oboe log)
