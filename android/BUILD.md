# M14 Force Android app

A thin Android shell around the web app at https://pikapoketcgmy-lgtm.github.io/m14force/.
It adds: location permission for the built-in browser view, picture upload, and `M14Native.isMock()`,
which the web app calls to refuse a clock-in when the phone's position comes from a fake-GPS app.

Build (Ubuntu packages `aapt apksigner zipalign dalvik-exchange android-sdk-platform-23`, icon = `../icon-192.png` as `res/drawable/icon.png`):

    AJ=/usr/lib/android-sdk/platforms/android-23/android.jar
    javac -source 8 -target 8 -bootclasspath $AJ -d out/classes src/com/m14force/guard/MainActivity.java
    dalvik-exchange --dex --output=out/classes.dex out/classes
    aapt package -f -M AndroidManifest.xml -S res -I $AJ -F out/unsigned.apk && (cd out && aapt add unsigned.apk classes.dex)
    zipalign -f 4 out/unsigned.apk out/aligned.apk
    apksigner sign --ks m14force-release.jks --ks-key-alias m14force --min-sdk-version 23 --out m14force.apk out/aligned.apk

Raise `android:versionCode` for every new build. Updates must be signed with the same keystore (`m14force-release.jks`, alias `m14force`).
The keystore and its password are held by the owner and are NOT in this repository.
