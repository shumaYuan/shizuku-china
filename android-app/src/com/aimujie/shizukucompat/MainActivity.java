package com.aimujie.shizukucompat;

import android.app.Activity;
import android.graphics.Color;
import android.os.Bundle;
import android.view.ViewGroup;
import android.webkit.JavascriptInterface;
import android.webkit.WebSettings;
import android.webkit.WebView;
import android.webkit.WebViewClient;

import java.io.BufferedReader;
import java.io.File;
import java.io.FileInputStream;
import java.io.InputStream;
import java.io.InputStreamReader;

public class MainActivity extends Activity {

    private static final String MODDIR = "/data/adb/modules/shizuku_compat";
    private WebView web;
    private int webBg = Color.parseColor("#0E1013");

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);

        web = new WebView(this);
        web.setBackgroundColor(webBg);
        web.setLayoutParams(new ViewGroup.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT));

        WebSettings s = web.getSettings();
        s.setJavaScriptEnabled(true);
        s.setDomStorageEnabled(true);
        s.setAllowFileAccess(true);
        s.setAllowContentAccess(true);
        s.setAllowFileAccessFromFileURLs(true);
        s.setAllowUniversalAccessFromFileURLs(true);
        s.setMediaPlaybackRequiresUserGesture(false);

        web.setWebViewClient(new WebViewClient());
        web.addJavascriptInterface(new Bridge(), "ksu");

        setContentView(web);
        // 页面直接打包在 APK 的 assets 里，不用 root 复制、不存在读不到的问题
        web.loadUrl("file:///android_asset/webroot/index.html");
    }

    /* 不同 root 方案 su 放的位置不一样，PATH 里也未必有，这里逐个试 */
    private static final String[] SU_PATHS = {
            "/system/bin/su",
            "/system/xbin/su",
            "/sbin/su",
            "/su/bin/su",
            "/debug_ramdisk/su",
            "/data/adb/ksu/bin/su",
            "/data/adb/magisk/su",
            "su"
    };

    private String[] runRoot(String cmd) {
        String lastErr = "";
        for (String su : SU_PATHS) {
            String[] r = runRootWith(su, cmd);
            if (!"-1".equals(r[0])) {
                return r;
            }
            lastErr = r[2];
        }
        return new String[]{"-1", "", "没有找到可用的 su，确认 KernelSU 已给本应用授权、临时 root 还在运行。\n" + lastErr};
    }

    private String[] runRootWith(String su, String cmd) {
        String[] out = new String[3];
        out[0] = "-1";
        out[1] = "";
        out[2] = "";
        try {
            ProcessBuilder pb = new ProcessBuilder(su, "-c", cmd);
            pb.redirectErrorStream(false);
            Process p = pb.start();
            final StringBuilder err = new StringBuilder();
            final InputStream es = p.getErrorStream();
            Thread t = new Thread(new Runnable() {
                @Override
                public void run() {
                    try {
                        BufferedReader r = new BufferedReader(new InputStreamReader(es, "UTF-8"));
                        String l;
                        while ((l = r.readLine()) != null) {
                            err.append(l).append('\n');
                        }
                    } catch (Throwable ignored) {
                    }
                }
            });
            t.start();
            String so = readAll(p.getInputStream());
            int code = p.waitFor();
            t.join(1000);
            out[0] = String.valueOf(code);
            out[1] = so;
            out[2] = err.toString();
        } catch (Throwable e) {
            out[0] = "-1";
            out[2] = e.toString();
        }
        return out;
    }

    private static String readAll(InputStream in) {
        StringBuilder sb = new StringBuilder();
        try {
            BufferedReader r = new BufferedReader(new InputStreamReader(in, "UTF-8"));
            char[] buf = new char[4096];
            int n;
            while ((n = r.read(buf)) > 0) {
                sb.append(buf, 0, n);
            }
        } catch (Throwable ignored) {
        }
        return sb.toString();
    }

    private static String jsStr(String s) {
        if (s == null) return "''";
        StringBuilder b = new StringBuilder(s.length() + 16);
        b.append('\'');
        for (int i = 0; i < s.length(); i++) {
            char c = s.charAt(i);
            switch (c) {
                case '\\': b.append("\\\\"); break;
                case '\'': b.append("\\'"); break;
                case '\n': b.append("\\n"); break;
                case '\r': b.append("\\r"); break;
                case '\t': b.append("\\t"); break;
                case '\u2028': b.append("\\u2028"); break;
                case '\u2029': b.append("\\u2029"); break;
                default:
                    if (c < 0x20) {
                        b.append(String.format("\\u%04x", (int) c));
                    } else {
                        b.append(c);
                    }
            }
        }
        b.append('\'');
        return b.toString();
    }

    private String readModuleInfo() {
        String id = "shizuku_compat";
        String name = "shizuku兼容";
        String version = "";
        String code = "";
        String author = "";
        try {
            File f = new File(MODDIR + "/module.prop");
            if (f.exists()) {
                BufferedReader r = new BufferedReader(new InputStreamReader(new FileInputStream(f), "UTF-8"));
                String l;
                while ((l = r.readLine()) != null) {
                    int i = l.indexOf('=');
                    if (i <= 0) continue;
                    String k = l.substring(0, i).trim();
                    String v = l.substring(i + 1).trim();
                    if ("id".equals(k)) id = v;
                    else if ("name".equals(k)) name = v;
                    else if ("version".equals(k)) version = v;
                    else if ("versionCode".equals(k)) code = v;
                    else if ("author".equals(k)) author = v;
                }
                r.close();
            }
        } catch (Throwable ignored) {
        }
        return "{\"id\":\"" + id + "\",\"name\":\"" + name + "\",\"version\":\"" + version
                + "\",\"versionCode\":\"" + code + "\",\"author\":\"" + author + "\"}";
    }

    public class Bridge {

        @JavascriptInterface
        public String moduleInfo() {
            return readModuleInfo();
        }

        @JavascriptInterface
        public void exec(final String command, String options, final String callback) {
            new Thread(new Runnable() {
                @Override
                public void run() {
                    final String[] r = runRoot(command);
                    final String js = "window['" + callback + "'](" + r[0] + "," + jsStr(r[1]) + "," + jsStr(r[2]) + ")";
                    runOnUiThread(new Runnable() {
                        @Override
                        public void run() {
                            web.evaluateJavascript(js, null);
                        }
                    });
                }
            }).start();
        }
    }
}
