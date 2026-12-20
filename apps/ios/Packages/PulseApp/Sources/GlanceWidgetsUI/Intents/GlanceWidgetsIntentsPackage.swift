import AppIntents

/// Declares this package's App Intents types (the widget configuration intent and the server entity) to the build's
/// metadata extraction. A target that uses them lists this package in its own `AppIntentsPackage`; without it the
/// widget editor shows no server parameter.
public struct GlanceWidgetsIntentsPackage: AppIntentsPackage {}
