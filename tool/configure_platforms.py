#!/usr/bin/env python3
"""Run once after `flutter create --platforms=android,ios --org app.storyteller .`
Patches the generated Android/iOS projects with what Storyteller needs:
background audio, web-auth callback (storyteller://), camera (QR login) and
cleartext loopback (the reader serves the EPUB from 127.0.0.1)."""
import pathlib, re, plistlib, sys

root = pathlib.Path(__file__).resolve().parent.parent

# ---------------- Android
man = root / 'android/app/src/main/AndroidManifest.xml'
if man.exists():
    s = man.read_text()
    perms = ['INTERNET', 'WAKE_LOCK', 'FOREGROUND_SERVICE', 'FOREGROUND_SERVICE_MEDIA_PLAYBACK', 'CAMERA', 'POST_NOTIFICATIONS']
    add = ''.join(f'    <uses-permission android:name="android.permission.{p}"/>\n' for p in perms if p not in s)
    if add:
        s = s.replace('<application', add + '    <application', 1)
    if 'usesCleartextTraffic' not in s:
        s = s.replace('<application', '<application android:usesCleartextTraffic="true"', 1)
    if 'AudioService' not in s:
        extra = '''
        <service android:name="com.ryanheise.audioservice.AudioService"
            android:foregroundServiceType="mediaPlayback"
            android:exported="true" tools:ignore="Instantiatable">
            <intent-filter><action android:name="android.media.browse.MediaBrowserService"/></intent-filter>
        </service>
        <receiver android:name="com.ryanheise.audioservice.MediaButtonReceiver"
            android:exported="true" tools:ignore="Instantiatable">
            <intent-filter><action android:name="android.intent.action.MEDIA_BUTTON"/></intent-filter>
        </receiver>
        <activity android:name="com.linusu.flutter_web_auth_2.CallbackActivity" android:exported="true">
            <intent-filter android:label="storyteller_auth">
                <action android:name="android.intent.action.VIEW"/>
                <category android:name="android.intent.category.DEFAULT"/>
                <category android:name="android.intent.category.BROWSABLE"/>
                <data android:scheme="storyteller"/>
            </intent-filter>
        </activity>
'''
        s = s.replace('</application>', extra + '    </application>', 1)
    if 'xmlns:tools' not in s:
        s = s.replace('<manifest ', '<manifest xmlns:tools="http://schemas.android.com/tools" ', 1)
    man.write_text(s)
    for kt in (root / 'android/app/src/main').rglob('MainActivity.kt'):
        t = kt.read_text()
        t = t.replace('import io.flutter.embedding.android.FlutterActivity', 'import com.ryanheise.audioservice.AudioServiceActivity')
        t = t.replace(': FlutterActivity()', ': AudioServiceActivity()')
        kt.write_text(t)
    print('patched android')

# ---------------- iOS
plist = root / 'ios/Runner/Info.plist'
if plist.exists():
    d = plistlib.loads(plist.read_bytes())
    d['UIBackgroundModes'] = sorted(set(d.get('UIBackgroundModes', []) + ['audio']))
    d['NSCameraUsageDescription'] = 'Used to scan the QR code that signs you in to your Storyteller server.'
    d.setdefault('NSAppTransportSecurity', {})['NSAllowsLocalNetworking'] = True
    d['NSAppTransportSecurity']['NSAllowsArbitraryLoadsInWebContent'] = True
    urls = d.get('CFBundleURLTypes', [])
    if not any('storyteller' in u.get('CFBundleURLSchemes', []) for u in urls):
        urls.append({'CFBundleURLName': 'storyteller', 'CFBundleURLSchemes': ['storyteller']})
    d['CFBundleURLTypes'] = urls
    plist.write_bytes(plistlib.dumps(d))
    print('patched ios')
