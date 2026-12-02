package shizukucompat;

import android.content.Context;
import android.content.pm.ApplicationInfo;
import android.content.pm.PackageInfo;
import android.content.pm.PackageManager;
import android.graphics.Bitmap;
import android.graphics.Canvas;
import android.graphics.drawable.Drawable;
import android.os.Looper;
import android.util.Base64;

import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.IOException;
import java.lang.reflect.Method;
import java.util.ArrayList;
import java.util.Collections;
import java.util.Comparator;
import java.util.List;

/**
 * Shizuku 兼容模块的探测器。
 *
 * 以 app_process 方式运行（KernelSU 的 root 环境），做三件事：
 *   1. 找出所有声明了 Shizuku 权限（moe.shizuku.manager.permission.API_V23）的应用
 *   2. 读取这些应用的名称、UID、是否已授权
 *   3. 把应用图标渲染成 PNG 并缓存，供模块 WebUI 显示
 *
 * 用法：
 *   app_process /system/bin shizukucompat.Probe pkgs
 *   app_process /system/bin shizukucompat.Probe state /data/adb/shizuku_compat
 *   app_process /system/bin shizukucompat.Probe icon  com.example.app
 */
public final class Probe {

    private static final String PERM = "moe.shizuku.manager.permission.API_V23";
    private static final String SHIZUKU_PKG = "moe.shizuku.privileged.api";
    private static final int ICON_SIZE = 96;

    private static Context sContext;

    private Probe() {
    }

    public static void main(String[] args) {
        try {
            Looper.prepareMainLooper();
        } catch (Throwable ignored) {
        }

        int code;
        try {
            if (args.length == 0) {
                System.err.println("usage: pkgs | state <dir> | icon <pkg>");
                code = 2;
            } else if ("pkgs".equals(args[0])) {
                code = pkgs();
            } else if ("state".equals(args[0])) {
                code = state(args.length > 1 ? args[1] : "/data/adb/shizuku_compat");
            } else if ("icon".equals(args[0]) && args.length > 1) {
                code = icon(args[1]);
            } else {
                System.err.println("unknown mode");
                code = 2;
            }
        } catch (Throwable tr) {
            System.err.println("ERROR " + tr);
            code = 3;
        }
        // System.out 是带缓冲的，app_process 里必须手动 flush，否则 exit 会把内容丢掉
        System.out.flush();
        System.err.flush();
        System.exit(code);
    }

    // ------------------------------------------------------------------ 模式

    private static int pkgs() throws Exception {
        PackageManager pm = context().getPackageManager();
        List<PackageInfo> packages = installed(pm);
        StringBuilder sb = new StringBuilder();
        for (PackageInfo pi : packages) {
            sb.append(pi.packageName).append('\n');
        }
        System.out.print(sb);
        return 0;
    }

    private static int state(String dir) throws Exception {
        PackageManager pm = context().getPackageManager();
        File dataDir = new File(dir);
        File stateDir = new File(dataDir, "state");
        File iconDir = new File(dataDir, "icons");
        //noinspection ResultOfMethodCallIgnored
        iconDir.mkdirs();

        int enabled = readInt(new File(stateDir, "enabled"), 1);
        int autoNew = readInt(new File(stateDir, "auto_new"), 1);
        int restartApp = readInt(new File(stateDir, "restart_app"), 0);
        int autoSync = readInt(new File(stateDir, "auto_sync"), 1);
        int pendingSync = readInt(new File(stateDir, "pending_sync"), 0);

        List<Item> items = new ArrayList<>();
        for (PackageInfo pi : installed(pm)) {
            if (pi.applicationInfo == null) {
                continue;
            }
            Item item = new Item();
            item.pkg = pi.packageName;
            item.ai = pi.applicationInfo;
            item.uid = pi.applicationInfo.uid;
            item.system = (pi.applicationInfo.flags & ApplicationInfo.FLAG_SYSTEM) != 0;
            try {
                CharSequence label = pm.getApplicationLabel(pi.applicationInfo);
                item.label = label == null ? pi.packageName : label.toString();
            } catch (Throwable tr) {
                item.label = pi.packageName;
            }
            item.granted = granted(pm, pi.packageName);
            item.selected = readInt(new File(new File(stateDir, "apps"), pi.packageName), -1);
            items.add(item);
        }

        Collections.sort(items, new Comparator<Item>() {
            @Override
            public int compare(Item a, Item b) {
                return a.label.compareToIgnoreCase(b.label);
            }
        });

        StringBuilder out = new StringBuilder(4096);
        out.append("{\"ok\":1,\"mode\":\"dex\"");
        out.append(",\"enabled\":").append(enabled);
        out.append(",\"autoNew\":").append(autoNew);
        out.append(",\"restartApp\":").append(restartApp);
        out.append(",\"autoSync\":").append(autoSync);
        out.append(",\"pendingSync\":").append(pendingSync);
        out.append(",\"shizuku\":").append(shizukuJson(pm));
        out.append(",\"apps\":[");
        boolean first = true;
        // 图标 base64 总量上限：超出后剩余应用用首字母色块，避免整包 JSON 过大
        long iconBudget = 100 * 1024;
        for (Item item : items) {
            if (!first) {
                out.append(',');
            }
            first = false;
            String icon = "";
            if (iconBudget > 0) {
                icon = iconBase64(pm, item.pkg, iconDir);
                iconBudget -= icon.length();
            }
            out.append("{\"pkg\":\"").append(escape(item.pkg)).append("\"");
            out.append(",\"label\":\"").append(escape(item.label)).append("\"");
            out.append(",\"uid\":").append(item.uid);
            out.append(",\"sys\":").append(item.system ? 1 : 0);
            out.append(",\"granted\":").append(item.granted ? 1 : 0);
            out.append(",\"selected\":").append(item.selected);
            out.append(",\"icon\":\"").append(icon).append("\"}");
        }
        out.append("]}");
        System.out.print(out);
        return 0;
    }

    private static int icon(String pkg) throws Exception {
        PackageManager pm = context().getPackageManager();
        System.out.print(iconBase64(pm, pkg, null));
        return 0;
    }

    // ------------------------------------------------------------- 内部实现

    private static List<PackageInfo> installed(PackageManager pm) {
        List<PackageInfo> result = new ArrayList<>();
        List<PackageInfo> all;
        try {
            all = pm.getInstalledPackages(PackageManager.GET_PERMISSIONS);
        } catch (Throwable tr) {
            all = new ArrayList<>();
        }
        for (PackageInfo pi : all) {
            if (pi == null || pi.requestedPermissions == null) {
                continue;
            }
            for (String p : pi.requestedPermissions) {
                if (PERM.equals(p)) {
                    result.add(pi);
                    break;
                }
            }
        }
        return result;
    }

    private static boolean granted(PackageManager pm, String pkg) {
        try {
            return pm.checkPermission(PERM, pkg) == PackageManager.PERMISSION_GRANTED;
        } catch (Throwable tr) {
            return false;
        }
    }

    private static String shizukuJson(PackageManager pm) {
        int installed = 0;
        String version = "";
        try {
            PackageInfo pi = pm.getPackageInfo(SHIZUKU_PKG, 0);
            if (pi != null) {
                installed = 1;
                version = pi.versionName == null ? "" : pi.versionName;
            }
        } catch (Throwable ignored) {
        }
        return "{\"installed\":" + installed
                + ",\"running\":" + (running() ? 1 : 0)
                + ",\"version\":\"" + escape(version) + "\"}";
    }

    /** 通过 /proc 判断 Shizuku 服务进程是否在跑（进程名 shizuku_server）。 */
    private static boolean running() {
        File[] files = new File("/proc").listFiles();
        if (files == null) {
            return false;
        }
        for (File f : files) {
            String name = f.getName();
            if (name.isEmpty() || !Character.isDigit(name.charAt(0))) {
                continue;
            }
            File cmdline = new File(f, "cmdline");
            try {
                byte[] buf = readAll(cmdline, 512);
                if (buf.length == 0) {
                    continue;
                }
                String s = new String(buf, "UTF-8");
                if (s.contains("shizuku_server") || s.contains("moe.shizuku.server.ShizukuService")) {
                    return true;
                }
            } catch (Throwable ignored) {
            }
        }
        return false;
    }

    private static String iconBase64(PackageManager pm, String pkg, File cacheDir) {
        File cache = cacheDir == null ? null : new File(cacheDir, pkg + ".png");
        if (cache != null && cache.isFile() && cache.length() > 0) {
            try {
                return Base64.encodeToString(readAll(cache, 256 * 1024), Base64.NO_WRAP);
            } catch (Throwable ignored) {
            }
        }
        byte[] png = renderIcon(pm, pkg);
        if (png == null) {
            return "";
        }
        if (cache != null) {
            try {
                FileOutputStream fos = new FileOutputStream(cache);
                fos.write(png);
                fos.close();
            } catch (Throwable ignored) {
            }
        }
        return Base64.encodeToString(png, Base64.NO_WRAP);
    }

    private static byte[] renderIcon(PackageManager pm, String pkg) {
        Bitmap bitmap = null;
        try {
            Drawable drawable = pm.getApplicationIcon(pkg);
            bitmap = Bitmap.createBitmap(ICON_SIZE, ICON_SIZE, Bitmap.Config.ARGB_8888);
            Canvas canvas = new Canvas(bitmap);
            drawable.setBounds(0, 0, ICON_SIZE, ICON_SIZE);
            drawable.draw(canvas);
            ByteArrayOutputStream bos = new ByteArrayOutputStream();
            bitmap.compress(Bitmap.CompressFormat.PNG, 100, bos);
            return bos.toByteArray();
        } catch (Throwable tr) {
            return null;
        } finally {
            if (bitmap != null) {
                bitmap.recycle();
            }
        }
    }

    private static int readInt(File file, int def) {
        try {
            byte[] b = readAll(file, 64);
            if (b.length == 0) {
                return def;
            }
            String s = new String(b, "UTF-8").trim();
            return "1".equals(s) ? 1 : ("0".equals(s) ? 0 : def);
        } catch (Throwable tr) {
            return def;
        }
    }

    private static byte[] readAll(File file, int limit) throws IOException {
        FileInputStream fis = new FileInputStream(file);
        try {
            ByteArrayOutputStream bos = new ByteArrayOutputStream();
            byte[] buf = new byte[8192];
            int n;
            while ((n = fis.read(buf)) > 0) {
                bos.write(buf, 0, n);
                if (bos.size() >= limit) {
                    break;
                }
            }
            return bos.toByteArray();
        } finally {
            try {
                fis.close();
            } catch (IOException ignored) {
            }
        }
    }

    private static String escape(String s) {
        if (s == null) {
            return "";
        }
        StringBuilder sb = new StringBuilder(s.length() + 8);
        for (int i = 0; i < s.length(); i++) {
            char c = s.charAt(i);
            switch (c) {
                case '"':
                    sb.append("\\\"");
                    break;
                case '\\':
                    sb.append("\\\\");
                    break;
                case '\n':
                    sb.append("\\n");
                    break;
                case '\r':
                    sb.append("\\r");
                    break;
                case '\t':
                    sb.append("\\t");
                    break;
                default:
                    if (c < 0x20) {
                        sb.append(String.format("\\u%04x", (int) c));
                    } else {
                        sb.append(c);
                    }
            }
        }
        return sb.toString();
    }

    private static Context context() throws Exception {
        if (sContext != null) {
            return sContext;
        }
        Class<?> activityThread = Class.forName("android.app.ActivityThread");

        Object thread = null;
        try {
            Method systemMain = activityThread.getDeclaredMethod("systemMain");
            systemMain.setAccessible(true);
            thread = systemMain.invoke(null);
        } catch (Throwable ignored) {
        }
        if (thread == null) {
            Method current = activityThread.getDeclaredMethod("currentActivityThread");
            current.setAccessible(true);
            thread = current.invoke(null);
        }
        if (thread == null) {
            throw new IllegalStateException("ActivityThread 不可用");
        }

        Object ctx = null;
        try {
            Method getSystemContext = activityThread.getDeclaredMethod("getSystemContext");
            getSystemContext.setAccessible(true);
            ctx = getSystemContext.invoke(thread);
        } catch (Throwable ignored) {
        }
        if (ctx == null) {
            Method currentApplication = activityThread.getDeclaredMethod("currentApplication");
            currentApplication.setAccessible(true);
            ctx = currentApplication.invoke(null);
        }
        if (ctx == null) {
            throw new IllegalStateException("Context 不可用");
        }
        sContext = (Context) ctx;

        // systemMain() 会把进程名改成 system_process，这里改回来，免得在任务管理器里看着奇怪
        try {
            Class<?> ddm = Class.forName("android.ddm.DdmHandleAppName");
            Method setAppName = ddm.getDeclaredMethod("setAppName", String.class, int.class);
            setAppName.setAccessible(true);
            setAppName.invoke(null, "shizuku_compat", 0);
        } catch (Throwable ignored) {
        }

        return sContext;
    }

    private static final class Item {
        String pkg;
        String label;
        ApplicationInfo ai;
        int uid;
        boolean system;
        boolean granted;
        int selected;
    }
}
