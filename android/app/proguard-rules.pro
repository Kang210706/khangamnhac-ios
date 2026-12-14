# Keep KhangMusic native classes and DSP singleton
-keep class com.khangmusic.khangamnhac_mobile.** { *; }

# Keep just_audio plugin classes and private fields accessed via reflection
-keep class com.ryanheise.just_audio.** { *; }

# Keep Media3 / ExoPlayer classes and methods accessed via reflection for offload & aux reverb
-keep class androidx.media3.common.AuxEffectInfo {
    public <init>(int, float);
}
-keep interface androidx.media3.common.Player {
    public androidx.media3.common.TrackSelectionParameters getTrackSelectionParameters();
    public void setTrackSelectionParameters(androidx.media3.common.TrackSelectionParameters);
}
-keep class androidx.media3.common.TrackSelectionParameters {
    public androidx.media3.common.TrackSelectionParameters$Builder buildUpon();
}
-keep class androidx.media3.common.TrackSelectionParameters$Builder {
    public androidx.media3.common.TrackSelectionParameters$Builder setAudioOffloadPreferences(androidx.media3.common.TrackSelectionParameters$AudioOffloadPreferences);
    public androidx.media3.common.TrackSelectionParameters build();
}
-keep class androidx.media3.common.TrackSelectionParameters$AudioOffloadPreferences { *; }
-keep class androidx.media3.common.TrackSelectionParameters$AudioOffloadPreferences$Builder {
    public <init>();
    public androidx.media3.common.TrackSelectionParameters$AudioOffloadPreferences$Builder setAudioOffloadMode(int);
    public androidx.media3.common.TrackSelectionParameters$AudioOffloadPreferences build();
}
-keep interface androidx.media3.exoplayer.ExoPlayer {
    public androidx.media3.common.TrackSelectionParameters getTrackSelectionParameters();
    public void setTrackSelectionParameters(androidx.media3.common.TrackSelectionParameters);
    public void setAuxEffectInfo(androidx.media3.common.AuxEffectInfo);
}
-keepclassmembers class * implements androidx.media3.exoplayer.ExoPlayer {
    public androidx.media3.common.TrackSelectionParameters getTrackSelectionParameters();
    public void setTrackSelectionParameters(androidx.media3.common.TrackSelectionParameters);
    public void setAuxEffectInfo(androidx.media3.common.AuxEffectInfo);
}
