import java.io.File
import java.util.Base64
import java.util.Properties
import org.gradle.api.GradleException

plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Load signing properties from key.properties if present (populated by CI).
val keyPropertiesFile = rootProject.file("key.properties")
val keyProperties = Properties().apply {
    if (keyPropertiesFile.exists()) keyPropertiesFile.inputStream().use { load(it) }
}

val requestedTasks = gradle.startParameter.taskNames.map { it.lowercase() }
val requiresReleaseSigning = requestedTasks.any {
    "release" in it || "bundle" in it || "publish" in it
}

// The owner's development preview (`-PcodewalkPreview=true`) installs beside
// the production app under its own ID and label; without the property the
// production identity is untouched, and a release never carries the preview.
val codewalkPreview = providers.gradleProperty("codewalkPreview").orNull == "true"
if (codewalkPreview && requiresReleaseSigning) {
    throw GradleException("The development preview identity cannot be used for a release build.")
}

// `--dart-define=CODEWALK_PLAY=true` makes the Google Play bundle, which has no
// updater of its own (#737). Read from the property Flutter hands the Dart
// compiler, so the two halves of the app cannot disagree.
val playDefines = providers.gradleProperty("dart-defines").orNull.orEmpty()
    .split(",").filter { it.isNotBlank() }
    .map { String(Base64.getDecoder().decode(it), Charsets.UTF_8) }
    .filter { it.substringBefore("=") == "CODEWALK_PLAY" }
    .map { it.substringAfter("=", "") }
    .toSet()
if (playDefines.size > 1 || playDefines.any { it != "true" && it != "false" }) {
    throw GradleException("CODEWALK_PLAY must be true or false, once: $playDefines")
}
val codewalkPlay = "true" in playDefines
if (codewalkPlay && codewalkPreview) {
    throw GradleException("The Google Play build and the development preview cannot be combined.")
}
if (codewalkPlay && requestedTasks.any { !it.endsWith("bundlerelease") }) {
    throw GradleException("CODEWALK_PLAY is only for the release bundle: the APK keeps its updater.")
}
if (!codewalkPlay && requestedTasks.any {
        "bundle" in it && "debug" !in it && "profile" !in it
    }
) {
    throw GradleException("A release bundle is for Google Play: pass --dart-define=CODEWALK_PLAY=true.")
}

val releaseStoreFile = resolveSigningFile(
    keyProperties.getProperty("storeFile"),
)

// The owner's preview key and its passwords stay outside the repository, in the folder
// above the project root: `../codewalk-v2-preview-signing.keystore` and its sibling
// `codewalk-v2-preview-signing.properties` (keyAlias, storePassword, keyPassword).
val previewKeystore = rootProject.file("../../codewalk-v2-preview-signing.keystore")
val previewProperties = Properties().apply {
    val file = previewKeystore.resolveSibling("codewalk-v2-preview-signing.properties")
    if (codewalkPreview && previewKeystore.exists() && file.exists()) {
        file.inputStream().use { load(it) }
    }
}

fun requiredPreviewProperty(name: String): String =
    previewProperties.getProperty(name)
        ?: throw GradleException("The preview keystore is installed, but $name is missing from codewalk-v2-preview-signing.properties.")

fun requireReleaseSigningConfig() {
    if (!keyPropertiesFile.exists()) {
        throw GradleException(
            "Missing android/key.properties. Refusing to build a release APK with the debug key.",
        )
    }
    if (releaseStoreFile == null || !releaseStoreFile.exists()) {
        throw GradleException(
            "Release keystore not found for android release signing. Check storeFile in android/key.properties.",
        )
    }
}

fun resolveSigningFile(rawValue: String?): File? {
    if (rawValue.isNullOrBlank()) return null

    val trimmed = rawValue.trim()
    val userHome = System.getProperty("user.home")
    val currentHomeDir = File(userHome)

    return when {
        trimmed.startsWith("~/") -> File(userHome, trimmed.removePrefix("~/"))
        File(trimmed).isAbsolute -> {
            val absoluteFile = File(trimmed)
            if (absoluteFile.exists()) {
                absoluteFile
            } else {
                val homeParent = currentHomeDir.parentFile
                val homePrefix = homeParent?.absolutePath?.let { "$it${File.separator}" }
                if (homePrefix != null && trimmed.startsWith(homePrefix)) {
                    val pathAfterNamedHome = trimmed.removePrefix(homePrefix)
                    val separatorIndex = pathAfterNamedHome.indexOf(File.separatorChar)
                    if (separatorIndex >= 0) {
                        File(currentHomeDir, pathAfterNamedHome.substring(separatorIndex + 1))
                    } else {
                        absoluteFile
                    }
                } else {
                    absoluteFile
                }
            }
        }
        else -> {
            val homeRelative = File(userHome, trimmed)
            if (homeRelative.exists()) homeRelative else rootProject.file(trimmed)
        }
    }
}

android {
    namespace = "com.verseles.codewalk"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = "28.2.13676358"

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
        isCoreLibraryDesugaringEnabled = true
    }

    // The optional local speech model (#637, ADR-069) calls sherpa-onnx's C
    // library only; its C++ wrapper stays out of the package.
    packaging {
        jniLibs {
            excludes += setOf("**/libsherpa-onnx-cxx-api.so")
        }
    }

    sourceSets.getByName("main").kotlin.srcDir(
        if (codewalkPlay) "src/play/kotlin" else "src/github/kotlin",
    )

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.verseles.codewalk"
        if (codewalkPreview) applicationIdSuffix = ".v2preview"
        manifestPlaceholders["appLabel"] = if (codewalkPreview) "CodeWalk v2 Preview" else "CodeWalk"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        // Play must not offer the app to a device whose libapp.so it lacks. The
        // APK chooses its ABI with splits, which refuse a filter.
        if (codewalkPlay) {
            ndk {
                abiFilters.clear()
                abiFilters += "arm64-v8a"
            }
        }
        testInstrumentationRunner = "androidx.test.runner.AndroidJUnitRunner"
    }

    signingConfigs {
        if (keyPropertiesFile.exists()) {
            create("release") {
                keyAlias = keyProperties["keyAlias"] as String
                keyPassword = keyProperties["keyPassword"] as String
                storeFile = releaseStoreFile
                storePassword = keyProperties["storePassword"] as String
            }
        }
        if (codewalkPreview && previewKeystore.exists()) {
            create("preview") {
                storeFile = previewKeystore
                keyAlias = requiredPreviewProperty("keyAlias")
                keyPassword = requiredPreviewProperty("keyPassword")
                storePassword = requiredPreviewProperty("storePassword")
            }
        }
    }

    buildTypes {
        release {
            if (requiresReleaseSigning) {
                requireReleaseSigningConfig()
            }
            signingConfig = if (keyPropertiesFile.exists())
                signingConfigs.getByName("release")
            else
                signingConfigs.getByName("debug")
        }
        // Preview builds (profile) use the preview key when it is installed here;
        // without it they keep Flutter's debug signing.
        configureEach {
            if (name == "profile" && codewalkPreview && previewKeystore.exists()) {
                signingConfig = signingConfigs.getByName("preview")
            }
        }
    }

}

androidComponents {
    onVariants { variant ->
        if (codewalkPlay) {
            variant.sources.manifests.addStaticManifestFile("src/play/AndroidManifest.xml")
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

// The push connector asks for the JVM build of Tink, whose classes the Android
// build that keeps the saved sign-ins already has (#688).
configurations.all {
    resolutionStrategy.dependencySubstitution {
        substitute(module("com.google.crypto.tink:tink"))
            .using(module("com.google.crypto.tink:tink-android:1.24.0"))
    }
}

dependencies {
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.5")
    // Physical activity, to notice a car (#667, ADR-077). The version
    // geolocator_android already packs, which app code cannot see.
    implementation("com.google.android.gms:play-services-location:21.2.0")
    androidTestImplementation("androidx.test:core-ktx:1.6.1")
    androidTestImplementation("androidx.test.ext:junit-ktx:1.2.1")
    androidTestImplementation("androidx.test:runner:1.6.2")
}
