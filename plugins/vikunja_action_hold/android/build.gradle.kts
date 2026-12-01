group = "io.vikunja.vikunja_action_hold"
version = "1.0-SNAPSHOT"

plugins {
    id("com.android.library")
}

val apiLevelLint = providers.gradleProperty("vikunja.apiLevelLint").orNull == "true"

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

android {
    namespace = "io.vikunja.vikunja_action_hold"
    compileSdk = flutter.compileSdkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    sourceSets {
        getByName("main") {
            java.srcDirs("src/main/kotlin")
        }
    }

    defaultConfig {
        minSdk = 24
    }

    // Set only by tool/ci/android.sh, as in the app's build.gradle.kts.
    if (apiLevelLint) {
        lint {
            checkOnly += setOf("NewApi", "InlinedApi", "UnspecifiedRegisterReceiverFlag")
            error += setOf("NewApi", "InlinedApi", "UnspecifiedRegisterReceiverFlag")
            abortOnError = true
            checkDependencies = false
        }
    }
}

dependencies {
    // The app's version (androidx.work in its build.gradle.kts); it brings
    // the coroutines the worker runs on.
    implementation("androidx.work:work-runtime:2.11.2")
}
