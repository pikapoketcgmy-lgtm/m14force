package com.m14force.guard;

import android.Manifest;
import android.app.Activity;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.location.Location;
import android.location.LocationManager;
import android.net.Uri;
import android.os.Bundle;
import android.webkit.GeolocationPermissions;
import android.webkit.JavascriptInterface;
import android.webkit.ValueCallback;
import android.webkit.WebChromeClient;
import android.webkit.WebSettings;
import android.webkit.WebView;
import android.webkit.WebViewClient;

/** Thin shell around the M14 Force web app: location permission, picture upload, and a mock-location check. */
public class MainActivity extends Activity {
  static final String HOME = "https://pikapoketcgmy-lgtm.github.io/m14force/";
  static final int REQ_LOCATION = 1, REQ_FILE = 2;
  WebView web;
  GeolocationPermissions.Callback geoCallback;
  String geoOrigin;
  ValueCallback<Uri[]> fileCallback;

  @Override protected void onCreate(Bundle saved) {
    super.onCreate(saved);
    web = new WebView(this);
    setContentView(web);
    WebSettings s = web.getSettings();
    s.setJavaScriptEnabled(true);
    s.setDomStorageEnabled(true);
    s.setDatabaseEnabled(true);
    s.setGeolocationEnabled(true);
    s.setUserAgentString(s.getUserAgentString() + " M14ForceApp/1");
    web.addJavascriptInterface(new Bridge(), "M14Native");
    web.setWebViewClient(new WebViewClient() {
      @Override public boolean shouldOverrideUrlLoading(WebView v, String url) {
        if (url.startsWith(HOME)) return false;
        try { startActivity(new Intent(Intent.ACTION_VIEW, Uri.parse(url))); } catch (Exception e) { }
        return true;
      }
    });
    web.setWebChromeClient(new WebChromeClient() {
      @Override public void onGeolocationPermissionsShowPrompt(String origin, GeolocationPermissions.Callback cb) {
        if (!origin.startsWith("https://pikapoketcgmy-lgtm.github.io")) { cb.invoke(origin, false, false); return; }
        if (checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION) == PackageManager.PERMISSION_GRANTED) { cb.invoke(origin, true, false); return; }
        geoCallback = cb; geoOrigin = origin;
        requestPermissions(new String[] { Manifest.permission.ACCESS_FINE_LOCATION, Manifest.permission.ACCESS_COARSE_LOCATION }, REQ_LOCATION);
      }
      @Override public boolean onShowFileChooser(WebView v, ValueCallback<Uri[]> cb, FileChooserParams params) {
        if (fileCallback != null) fileCallback.onReceiveValue(null);
        fileCallback = cb;
        Intent i = new Intent(Intent.ACTION_GET_CONTENT);
        i.addCategory(Intent.CATEGORY_OPENABLE);
        i.setType("image/*");
        try { startActivityForResult(Intent.createChooser(i, "M14 Force"), REQ_FILE); }
        catch (Exception e) { fileCallback = null; cb.onReceiveValue(null); }
        return true;
      }
    });
    if (saved == null) web.loadUrl(HOME); else web.restoreState(saved);
  }

  @Override protected void onSaveInstanceState(Bundle out) { super.onSaveInstanceState(out); web.saveState(out); }

  @Override public void onRequestPermissionsResult(int code, String[] perms, int[] results) {
    if (code != REQ_LOCATION || geoCallback == null) return;
    boolean ok = false;
    for (int r : results) if (r == PackageManager.PERMISSION_GRANTED) ok = true;
    geoCallback.invoke(geoOrigin, ok, false);
    geoCallback = null;
  }

  @Override protected void onActivityResult(int code, int result, Intent data) {
    if (code != REQ_FILE || fileCallback == null) return;
    Uri u = result == RESULT_OK && data != null ? data.getData() : null;
    fileCallback.onReceiveValue(u == null ? null : new Uri[] { u });
    fileCallback = null;
  }

  @Override public void onBackPressed() { if (web.canGoBack()) web.goBack(); else super.onBackPressed(); }

  class Bridge {
    /** True when the phone's latest position (last 10 minutes) came from a mock-location app. */
    @JavascriptInterface public boolean isMock() {
      try {
        LocationManager lm = (LocationManager) getSystemService(LOCATION_SERVICE);
        long now = System.currentTimeMillis();
        for (String p : lm.getAllProviders()) {
          Location l = lm.getLastKnownLocation(p);
          if (l != null && l.isFromMockProvider() && now - l.getTime() < 10 * 60 * 1000L) return true;
        }
      } catch (Throwable e) { }
      return false;
    }
    @JavascriptInterface public String version() { return "1"; }
  }
}
