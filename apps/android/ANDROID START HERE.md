# Byte Force for Android

Built on 18 November 2026. Same app as the iPhone: the same screen (`Project/phone.html`),
the same C++ engine (`Project/Core.cpp`, compiled with the Android NDK), the same server,
English / Russian / Dari, currency + cents, offline mode, and two-step verification.

## Try it on the virtual phone (Android Studio)

1. Open Android Studio → **Open** → choose `Desktop/Byte Force Apps/Android` → **Open**.
2. Wait for "Gradle sync" to finish (bottom bar). The first time can take a few minutes.
3. At the top, choose the device **Medium Phone API 37** and press the green ▶ **Run**.
4. The virtual phone starts (slow the first time: if it says "System isn't responding", tap **Wait**).
5. Sign in with your account using the Mac keyboard. Test: expenses, Dari, currency, offline
   (on the virtual phone: swipe down from the top → turn on Airplane mode), two-step verification.

## Files

| File | What it does |
| --- | --- |
| `app/src/main/java/com/byteforce/tracker/MainActivity.java` | Shows the app screen (phone.html) |
| `app/src/main/java/com/byteforce/tracker/PhoneBridge.java` | Sign-in, offline sync, two-step (Android version of `Project/PhoneCloud.mm`) |
| `app/src/main/java/com/byteforce/tracker/TrackerLogic.java` | Applies changes on the phone using the C++ engine |
| `app/src/main/java/com/byteforce/tracker/SecureStore.java` | Encrypted storage with the Android Keystore (like the iPhone Keychain) |
| `app/src/main/cpp/` | Connects `Project/Core.cpp` to Android |

Edit the screen only in `Project/phone.html`: every Android build copies it in automatically.

## What was checked
- Debug and release builds succeed. Release APK: about 2.8 MB.
- On the virtual phone: the app opens, the login screen shows, the screen talks to the Java code.
- C++ engine self-test on Android: PASS (emoji note, category by name, bad amount rejected, cents → afghani).
- A wrong-password sign-in reached the server and came back "incorrect", as it should.
- NOT yet checked: signing in with a real account, offline sync and two-step on Android.

## Before Google Play
- Create a Google Play developer account ($25, once). New personal accounts must run a
  closed test with at least 12 testers for 14 days before going public.
- Make a signed **release** build (Android Studio → Build → Generate Signed App Bundle).
  Keep the signing key file and its password safe: without it you can never update the app.
- Final app name, icon and package id (`com.byteforce.tracker` now) — choose before the first upload;
  the package id can never change after that.
