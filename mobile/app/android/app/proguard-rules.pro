# R8 rules for the release builds (P12).
#
# Nothing here keeps app code by name: the activities and the messaging
# service are kept from the manifest, the method channels are wired in code,
# and Flutter, Firebase and Sentry ship their own consumer rules.

# Flutter's embedding refers to Play Core for deferred components, which this
# app does not use; without these R8 stops on the missing classes.
-dontwarn com.google.android.play.core.splitcompat.**
-dontwarn com.google.android.play.core.splitinstall.**
-dontwarn com.google.android.play.core.tasks.**

# Keep line numbers for the crash reports; the mapping file that turns the
# obfuscated names back is uploaded with the release (tool/release).
-keepattributes SourceFile,LineNumberTable
-renamesourcefileattribute SourceFile
