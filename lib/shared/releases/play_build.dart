/// Whether this is the Google Play build, which Play updates and which has no
/// updater of its own (#737). Android's Gradle build reads the same define.
const kPlayBuild = bool.fromEnvironment('CODEWALK_PLAY');
