// Runs on the TV box as the adb shell user (which may read every app's media session):
//   CLASSPATH=/data/local/tmp/tvmedia.dex app_process / TvMedia
// Prints one JSON line every second for the most relevant session, with the app's own
// length and artwork, which `dumpsys media_session` leaves out.
// `TvMedia icon <package>` prints that app's launcher icon as base64 PNG instead.
// Reads commands on stdin, one per line: toggle, stop, seek <ms>, skip <+/-ms>.
// `TvMedia once` prints one line and exits; `TvMedia dump` prints every session's metadata, for debugging.
import android.content.Context;
import android.graphics.Bitmap;
import android.media.MediaMetadata;
import android.media.session.MediaController;
import android.media.session.MediaSessionManager;
import android.media.session.PlaybackState;
import android.os.Looper;
import android.os.SystemClock;
import android.util.Base64;
import org.json.JSONObject;
import java.io.BufferedReader;
import java.io.ByteArrayOutputStream;
import java.io.InputStreamReader;
import java.lang.reflect.Constructor;
import java.lang.reflect.Field;
import java.util.List;

public class TvMedia {
    static String lastArtKey = "";
    static volatile MediaController current;

    public static void main(String[] args) throws Exception {
        Looper.prepareMainLooper();
        Context ctx = systemContext();
        if (args.length == 1 && args[0].equals("dump")) { // every metadata field of every session, for debugging
            for (MediaController mc : ctx.getSystemService(MediaSessionManager.class).getActiveSessions(null)) {
                System.out.println("== " + mc.getPackageName() + " extras=" + mc.getExtras());
                MediaMetadata md = mc.getMetadata();
                if (md == null) continue;
                for (String k : md.keySet()) {
                    Object v = md.getText(k);
                    if (v == null) v = md.getLong(k);
                    if (md.getBitmap(k) != null) v = "<bitmap>";
                    System.out.println("  " + k + " = " + v);
                }
                System.out.println("  description.mediaId = " + md.getDescription().getMediaId() + ", uri = " + md.getDescription().getMediaUri()
                    + ", extras = " + md.getDescription().getExtras());
            }
            return;
        }
        if (args.length == 2 && args[0].equals("icon")) {
            android.content.pm.PackageManager pm = ctx.getPackageManager();
            android.content.pm.ApplicationInfo ai = pm.getApplicationInfo(args[1], 0);
            int id = ai.icon != 0 ? ai.icon : ai.banner;
            android.content.res.Resources res = pm.getResourcesForApplication(ai);
            android.content.res.Resources.Theme theme = res.newTheme(); // adaptive (XML) icons need one
            Bitmap b = Bitmap.createBitmap(256, 256, Bitmap.Config.ARGB_8888);
            android.graphics.Canvas canvas = new android.graphics.Canvas(b);
            try {
                android.graphics.drawable.Drawable d = res.getDrawableForDensity(id, android.util.DisplayMetrics.DENSITY_XXXHIGH, theme);
                d.setBounds(0, 0, 256, 256);
                d.draw(canvas);
            } catch (android.content.res.Resources.NotFoundException e) {
                // this shell can't inflate some adaptive-icon XML: read its layers and draw them ourselves
                drawAdaptiveLayers(res, theme, id, canvas);
            }
            ByteArrayOutputStream bytes = new ByteArrayOutputStream();
            b.compress(Bitmap.CompressFormat.PNG, 100, bytes);
            System.out.println(Base64.encodeToString(bytes.toByteArray(), Base64.NO_WRAP));
            return;
        }
        MediaSessionManager msm = ctx.getSystemService(MediaSessionManager.class);
        boolean once = args.length > 0 && args[0].equals("once");
        if (!once) {
            Thread cmds = new Thread(TvMedia::readCommands);
            cmds.setDaemon(true);
            cmds.start();
        }
        while (true) {
            System.out.println(snapshot(msm.getActiveSessions(null)));
            System.out.flush();
            if (once) return;
            Thread.sleep(1000);
        }
    }

    // A Context without an app: same trick scrcpy uses for app_process tools.
    static Context systemContext() throws Exception {
        Class<?> at = Class.forName("android.app.ActivityThread");
        Constructor<?> c = at.getDeclaredConstructor();
        c.setAccessible(true);
        Object thread = c.newInstance();
        Field cur = at.getDeclaredField("sCurrentActivityThread");
        cur.setAccessible(true);
        cur.set(null, thread);
        Field sys = at.getDeclaredField("mSystemThread");
        sys.setAccessible(true);
        sys.setBoolean(thread, true);
        return (Context) at.getDeclaredMethod("getSystemContext").invoke(thread);
    }

    static String snapshot(List<MediaController> sessions) throws Exception {
        MediaController best = null;
        for (MediaController mc : sessions) { // playing beats paused beats anything else
            if (rank(mc) > rank(best)) best = mc;
        }
        current = best;
        JSONObject o = new JSONObject();
        if (best == null || rank(best) == 0) return o.toString();
        PlaybackState ps = best.getPlaybackState();
        MediaMetadata md = best.getMetadata();
        long pos = ps.getPosition();
        if (ps.getState() == PlaybackState.STATE_PLAYING && ps.getLastPositionUpdateTime() > 0) {
            pos += (long) ((SystemClock.elapsedRealtime() - ps.getLastPositionUpdateTime()) * ps.getPlaybackSpeed());
        }
        o.put("pkg", best.getPackageName());
        o.put("state", ps.getState());
        o.put("pos", Math.max(0, pos));
        if (md != null) {
            o.put("dur", md.getLong(MediaMetadata.METADATA_KEY_DURATION));
            CharSequence t = md.getDescription().getTitle(), s = md.getDescription().getSubtitle();
            o.put("title", t == null ? "" : t.toString());
            o.put("subtitle", s == null ? "" : s.toString());
            Bitmap art = md.getBitmap(MediaMetadata.METADATA_KEY_ART);
            if (art == null) art = md.getBitmap(MediaMetadata.METADATA_KEY_ALBUM_ART);
            if (art == null) art = md.getBitmap(MediaMetadata.METADATA_KEY_DISPLAY_ICON);
            String key = best.getPackageName() + "|" + o.optString("title") + "|" + (art == null ? "" : art.getWidth() + "x" + art.getHeight());
            if (art != null && !key.equals(lastArtKey)) { // send the picture only when it changes
                Bitmap small = Bitmap.createScaledBitmap(art, 300, Math.max(1, art.getHeight() * 300 / art.getWidth()), true);
                ByteArrayOutputStream bytes = new ByteArrayOutputStream();
                small.compress(Bitmap.CompressFormat.PNG, 100, bytes);
                o.put("art", Base64.encodeToString(bytes.toByteArray(), Base64.NO_WRAP));
            }
            if (art != null) o.put("artKey", key);
            lastArtKey = art == null ? "" : key;
        }
        return o.toString();
    }

    static void readCommands() {
        try {
            BufferedReader in = new BufferedReader(new InputStreamReader(System.in));
            for (String line; (line = in.readLine()) != null; ) {
                MediaController mc = current;
                if (mc == null) continue;
                String[] w = line.trim().split(" ");
                MediaController.TransportControls tc = mc.getTransportControls();
                PlaybackState ps = mc.getPlaybackState();
                switch (w[0]) {
                    case "stop": tc.stop(); break;
                    case "toggle":
                        if (ps != null && ps.getState() == PlaybackState.STATE_PLAYING) tc.pause(); else tc.play();
                        break;
                    case "seek": tc.seekTo(Long.parseLong(w[1])); break;
                    case "skip":
                        if (ps == null) break;
                        long pos = ps.getPosition();
                        if (ps.getState() == PlaybackState.STATE_PLAYING && ps.getLastPositionUpdateTime() > 0)
                            pos += (long) ((SystemClock.elapsedRealtime() - ps.getLastPositionUpdateTime()) * ps.getPlaybackSpeed());
                        tc.seekTo(Math.max(0, pos + Long.parseLong(w[1])));
                        break;
                }
            }
        } catch (Exception e) {
            System.err.println("command error: " + e);
        }
        System.exit(0); // stdin closed: the Mac side went away
    }

    static void drawAdaptiveLayers(android.content.res.Resources res, android.content.res.Resources.Theme theme,
                                   int id, android.graphics.Canvas canvas) throws Exception {
        android.content.res.XmlResourceParser x = res.getXml(id);
        int bg = 0, fg = 0;
        for (int ev = x.getEventType(); ev != org.xmlpull.v1.XmlPullParser.END_DOCUMENT; ev = x.next()) {
            if (ev != org.xmlpull.v1.XmlPullParser.START_TAG) continue;
            for (int i = 0; i < x.getAttributeCount(); i++) {
                int ref = x.getAttributeResourceValue(i, 0);
                if (ref == 0) continue;
                if (x.getName().equals("background")) bg = ref;
                if (x.getName().equals("foreground")) fg = ref;
            }
        }
        if (fg == 0) throw new IllegalStateException("no icon layers");
        // layers are 108dp with the visible icon in the middle 72dp: draw at 1.5x, centred
        int size = 256 * 3 / 2, off = -(size - 256) / 2;
        for (int ref : new int[] { bg, fg }) {
            if (ref == 0) continue;
            android.graphics.drawable.Drawable d;
            if (res.getResourceTypeName(ref).equals("color")) d = new android.graphics.drawable.ColorDrawable(res.getColor(ref, theme));
            else d = res.getDrawableForDensity(ref, android.util.DisplayMetrics.DENSITY_XXXHIGH, theme);
            d.setBounds(off, off, off + size, off + size);
            d.draw(canvas);
        }
    }

    // Apps that already show on the Mac by themselves: Spotify Connect puts TV playback in the Mac's Spotify app
    static final java.util.Set<String> SKIP = new java.util.HashSet<>(java.util.Arrays.asList("com.spotify.tv.android"));

    static int rank(MediaController mc) {
        if (mc == null || mc.getPlaybackState() == null || SKIP.contains(mc.getPackageName())) return 0;
        switch (mc.getPlaybackState().getState()) {
            case PlaybackState.STATE_PLAYING: case PlaybackState.STATE_BUFFERING: return 3;
            case PlaybackState.STATE_PAUSED: return 2;
            default: return 0;
        }
    }
}
