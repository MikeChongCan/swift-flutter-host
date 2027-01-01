# FlutterEngine looks up the module's registration method by reflection.
# The local AAR can lose the generated source's @Keep before host R8 runs.
-keep,includedescriptorclasses class io.flutter.plugins.GeneratedPluginRegistrant {
    public static void registerWith(io.flutter.embedding.engine.FlutterEngine);
}
