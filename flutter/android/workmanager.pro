# WorkManager opens its generated Room database during AndroidX Startup.
# Room 2.6 keeps the class, but R8 strict full mode also needs the constructor
# that Room invokes by reflection. Keep the rest of the members optimizable.
-keep class * extends androidx.room.RoomDatabase {
    <init>();
}
