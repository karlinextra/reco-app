# Minimal CMakeLists.txt for native_audio JUCE module

cmake_minimum_required(VERSION 3.15)
project(native_audio)

# Ensure all FFI symbols are exported for Android and other platforms
set(CMAKE_C_VISIBILITY_PRESET default)
set(CMAKE_CXX_VISIBILITY_PRESET default)
set(CMAKE_VISIBILITY_INLINES_HIDDEN OFF)

# Add JUCE as a subdirectory (after adding as submodule)
add_subdirectory(JUCE)

add_library(native_audio_app SHARED
    src/main.cpp
)

target_include_directories(native_audio_app
    PRIVATE
        ${CMAKE_CURRENT_SOURCE_DIR}/JUCE/modules
        ${CMAKE_CURRENT_SOURCE_DIR}/include
)

target_link_libraries(native_audio_app
    PRIVATE
        juce::juce_audio_devices
        juce::juce_audio_utils
        juce::juce_core
        juce::juce_events
)

# For Android-specific settings, see JUCE documentation:
# https://juce.com/discover/stories/juce-android-cmake

# --- [JUCE JNI glue for Android] ---
if(ANDROID)
    add_library(juce_jni SHARED
        JUCE/modules/juce_audio_devices/native/juce_android_JNIHelpers.cpp
        JUCE/modules/juce_audio_devices/native/juce_android_Midi.cpp
        JUCE/modules/juce_audio_devices/native/juce_android_Audio.cpp
        JUCE/modules/juce_core/native/juce_android_JNIHelpers.cpp
    )
    target_include_directories(juce_jni PRIVATE
        ${CMAKE_CURRENT_SOURCE_DIR}/JUCE/modules
    )
    target_link_libraries(juce_jni
        PRIVATE
            juce::juce_audio_devices
            juce::juce_audio_utils
            juce::juce_core
            juce::juce_events
    )
    set_target_properties(juce_jni PROPERTIES OUTPUT_NAME "juce_jni")
endif()