plugins {
    id("com.android.application")
}

android {
    namespace = "com.byteforce.tracker"
    compileSdk = 37

    defaultConfig {
        applicationId = "com.byteforce.tracker"
        minSdk = 26
        targetSdk = 37
        versionCode = 1
        versionName = "1.0"
        externalNativeBuild {
            cmake { cppFlags += "-std=c++17" }
        }
        ndk { abiFilters += listOf("arm64-v8a", "x86_64") }
    }

    // Your C++ tracker engine (Project/Core.cpp), shared with the iPhone app.
    externalNativeBuild {
        cmake { path = file("src/main/cpp/CMakeLists.txt") }
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    buildFeatures { buildConfig = true }

    buildTypes {
        release { isMinifyEnabled = false }
    }
}

// The app screen is the same phone.html the iPhone uses: copied in before every build,
// so there is only one copy to edit (apps/ios/phone.html).
val copyPhonePage by tasks.registering(Copy::class) {
    from(rootProject.file("../ios/phone.html"))
    into(layout.projectDirectory.dir("src/main/assets"))
}
tasks.named("preBuild") { dependsOn(copyPhonePage) }
