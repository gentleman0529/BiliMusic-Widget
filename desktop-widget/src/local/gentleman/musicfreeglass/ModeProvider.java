package local.gentleman.musicfreeglass;

import android.content.*;
import android.database.Cursor;
import android.net.Uri;
import android.os.*;
import java.io.*;
import java.nio.charset.StandardCharsets;

/** Local channel; only MusicFree can read commands and acknowledge its real mode. */
public final class ModeProvider extends ContentProvider {
    static final Object SIGNAL = new Object();
    public boolean onCreate() { return true; }
    public ParcelFileDescriptor openFile(Uri uri, String mode) throws FileNotFoundException {
        String[] pkgs = getContext().getPackageManager().getPackagesForUid(Binder.getCallingUid());
        boolean allowed = false;
        if (pkgs != null) for (String p : pkgs) if ("fun.upup.musicfree".equals(p)) allowed = true;
        if (!allowed || !"r".equals(mode)) throw new SecurityException("MusicFree only");
        SharedPreferences prefs = getContext().getSharedPreferences("mode_bridge", 0);
        String actual = uri.getQueryParameter("mode");
        String ack = uri.getQueryParameter("ack");
        if ("QUEUE".equals(actual) || "SHUFFLE".equals(actual) || "SINGLE".equals(actual)) {
            SharedPreferences.Editor edit = prefs.edit();
            if(uri.getQueryParameter("artwork")!=null) edit.putString("artwork",uri.getQueryParameter("artwork"));
            if(uri.getQueryParameter("queueSize")!=null) edit.putString("queueSize",uri.getQueryParameter("queueSize"));
            edit.putString("actual", actual).putLong("seen", System.currentTimeMillis());
            if (ack != null) try { edit.putLong("ack", Long.parseLong(ack)); } catch (NumberFormatException ignored) {}
            edit.apply();
            // Refresh only if the real mode changes.
            if (!actual.equals(prefs.getString("rendered", ""))) {
                prefs.edit().putString("rendered", actual).apply();
                long identity=Binder.clearCallingIdentity();
                try {
                    android.widget.RemoteViews view=new android.widget.RemoteViews(getContext().getPackageName(),R.layout.widget);
                    view.setImageViewResource(R.id.btn_shuffle,"SHUFFLE".equals(actual)?R.drawable.ic_shuffle:"SINGLE".equals(actual)?R.drawable.ic_single:R.drawable.ic_queue);
                    view.setContentDescription(R.id.btn_shuffle,"SHUFFLE".equals(actual)?"随机播放":"SINGLE".equals(actual)?"单曲循环":"列表循环");
                    android.appwidget.AppWidgetManager manager=android.appwidget.AppWidgetManager.getInstance(getContext());
                    manager.partiallyUpdateAppWidget(manager.getAppWidgetIds(new ComponentName(getContext(),GlassWidget.class)),view);
                } finally {Binder.restoreCallingIdentity(identity);}
            }
        }
        long command = prefs.getLong("command", 0);
        if (prefs.getLong("ack", 0) >= command || System.currentTimeMillis() - command > 10000) command = 0;
        String payload = "{\"command\":" + command + ",\"returnHome\":" + prefs.getBoolean("returnHome", false) + "}";
        ParcelFileDescriptor[] pipe;
        try { pipe = ParcelFileDescriptor.createPipe(); } catch (IOException e) { throw new FileNotFoundException(e.toString()); }
        new Thread(() -> {
            try (OutputStream out = new ParcelFileDescriptor.AutoCloseOutputStream(pipe[1])) {
                out.write(payload.getBytes(StandardCharsets.UTF_8));
            } catch (IOException ignored) {}
        }, "MusicFreeModeReply").start();
        return pipe[0];
    }
    public String getType(Uri uri) { return "application/json"; }
    public Cursor query(Uri u,String[] p,String s,String[] a,String o){throw new UnsupportedOperationException();}
    public Uri insert(Uri u,ContentValues v){throw new UnsupportedOperationException();}
    public int update(Uri u,ContentValues v,String s,String[] a){throw new UnsupportedOperationException();}
    public int delete(Uri u,String s,String[] a){throw new UnsupportedOperationException();}
}
