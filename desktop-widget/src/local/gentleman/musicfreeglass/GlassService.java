package local.gentleman.musicfreeglass;

import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.app.Service;
import android.appwidget.AppWidgetManager;
import android.content.ComponentName;
import android.content.Intent;
import android.content.pm.ServiceInfo;
import android.graphics.Bitmap;
import android.media.MediaMetadata;
import android.media.session.MediaController;
import android.media.session.MediaSessionManager;
import android.media.session.PlaybackState;
import android.os.Build;
import android.os.Handler;
import android.os.IBinder;
import android.os.Looper;
import android.util.DisplayMetrics;
import android.util.Log;
import android.widget.RemoteViews;

import java.util.List;

/**
 * 常驻前台服务：监听 MusicFree 的 MediaSession，实时刷新桌面组件。
 * MediaController 回调为主、2 秒轮询兜底，保证任何情况下都不会卡住。
 */
public class GlassService extends Service {

    public static final String ACTION_CONTROL = "local.gentleman.musicfreeglass.CONTROL";
    public static final String ACTION_REFRESH = "local.gentleman.musicfreeglass.REFRESH";
    public static final String EXTRA_CMD = "cmd";
    public static final String CMD_PREV = "prev";
    public static final String CMD_PLAY = "play";
    public static final String CMD_NEXT = "next";

    private static final String MUSIC_PKG = "local.gentleman.bilimusic";
    private static final String TAG = "GlassService";
    private static final int NOTI_ID = 1;
    private static final String CH = "glass_fg";
    private static final long POLL_MS = 1000;

    private Handler handler;
    private MediaSessionManager msm;
    private ComponentName nlsComponent;
    private volatile MediaController controller;
    private MediaController.Callback callback;
    private android.content.ServiceConnection playerBinding;

    private String lastKey = "";
    private String lastVisualKey = "";
    private String renderedMode = "";
    private Boolean renderedPlaying;
    private PlaybackState latestState;
    private long latestStateAt;
    private long healthAt;
    private boolean foregroundStarted;
    private final Runnable reconcile = () -> {
        if (controller != null) acceptState(controller.getPlaybackState());
        update(false);
    };
    private void acceptState(PlaybackState state) {
        if (state != null && state.getLastPositionUpdateTime() >= latestStateAt) {
            latestState = state;
            latestStateAt = state.getLastPositionUpdateTime();
        }
    }
    private void renderControl(boolean playing) {
        if (renderedPlaying != null && renderedPlaying == playing) return;
        RemoteViews v = new RemoteViews(getPackageName(), R.layout.widget);
        v.setImageViewResource(R.id.btn_play, playing ? R.drawable.ic_pause : R.drawable.ic_play);
        v.setContentDescription(R.id.btn_play, playing ? "暂停" : "播放");
        AppWidgetManager awm = AppWidgetManager.getInstance(this);
        int[] ids = awm.getAppWidgetIds(new ComponentName(this, GlassWidget.class));
        awm.partiallyUpdateAppWidget(ids, v);
        renderedPlaying = playing;
        Log.i(TAG, "control rendered playing=" + playing + " at=" + android.os.SystemClock.elapsedRealtime());
    }
    private Bitmap lastArt;
    private Bitmap bridgeArt;
    private long bridgeArtTime;
    private Bitmap visualArt;
    private int artRevision;
    private boolean lastHadSession = false;

    private final Runnable poll = new Runnable() {
        @Override
        public void run() {
            try {
                long now = android.os.SystemClock.elapsedRealtime();
                if (now - healthAt > 10000 || healthAt == 0) {
                    new java.io.File(getFilesDir(), "sync-health").createNewFile();
                    new java.io.File(getFilesDir(), "sync-health").setLastModified(System.currentTimeMillis());
                    healthAt = now;
                }
                tick();
            } catch (Throwable t) {
                Log.w(TAG, "poll", t);
            }
            android.os.PowerManager pm = getSystemService(android.os.PowerManager.class);
            handler.postDelayed(this, pm.isInteractive() ? POLL_MS : 15000);
        }
    };

    private final MediaSessionManager.OnActiveSessionsChangedListener sessionsListener =
            new MediaSessionManager.OnActiveSessionsChangedListener() {
                @Override
                public void onActiveSessionsChanged(List controllers) {
                    attachController();
                }
            };

    @Override
    public void onCreate() {
        super.onCreate();
        handler = new Handler(Looper.getMainLooper());
        grantUriPermission("fun.upup.musicfree", android.net.Uri.parse("content://local.gentleman.musicfreeglass.mode/command"), Intent.FLAG_GRANT_READ_URI_PERMISSION);
        msm = (MediaSessionManager) getSystemService(MEDIA_SESSION_SERVICE);
        nlsComponent = new ComponentName(this, MusicListener.class);
        startForegroundSafe();
        android.service.notification.NotificationListenerService.requestRebind(nlsComponent);
        try {
            msm.addOnActiveSessionsChangedListener(sessionsListener, nlsComponent, handler);
        } catch (Throwable t) {
            Log.w(TAG, "addOnActiveSessionsChangedListener", t);
        }
        attachController();
        handler.postDelayed(poll, 600);
    }

    @Override
    public int onStartCommand(Intent intent, int flags, int startId) {
        startForegroundSafe();
        if (intent != null) {
            String action = intent.getAction();
            if (ACTION_CONTROL.equals(action)) {
                String cmd = intent.getStringExtra(EXTRA_CMD);
                control(cmd);
            } else if (ACTION_REFRESH.equals(action)) {
                attachController();
                update(true);
            }
        }
        return START_STICKY;
    }

    @Override
    public void onDestroy() {
        handler.removeCallbacksAndMessages(null);
        if(playerBinding!=null) {try {unbindService(playerBinding);} catch(RuntimeException ignored){} playerBinding=null;}
        if (controller != null && callback != null) {
            try { controller.unregisterCallback(callback); } catch (Throwable ignored) {}
        }
        try { msm.removeOnActiveSessionsChangedListener(sessionsListener); } catch (Throwable ignored) {}
        super.onDestroy();
    }

    @Override
    public IBinder onBind(Intent intent) {
        return null;
    }

    private void startForegroundSafe() {
        if (foregroundStarted) return;
        try {
            NotificationManager nm = getSystemService(NotificationManager.class);
            if (Build.VERSION.SDK_INT >= 26) {
                nm.createNotificationChannel(new NotificationChannel(
                        CH, "组件服务", NotificationManager.IMPORTANCE_MIN));
            }
            Notification.Builder b = Build.VERSION.SDK_INT >= 26
                    ? new Notification.Builder(this, CH) : new Notification.Builder(this);
            b.setSmallIcon(R.drawable.ic_stat)
             .setContentTitle("MusicFree 毛玻璃")
             .setContentText("正在同步播放状态")
             .setOngoing(true)
             .setShowWhen(false);
            if (Build.VERSION.SDK_INT >= 31) {
                b.setForegroundServiceBehavior(Notification.FOREGROUND_SERVICE_IMMEDIATE);
            }
            Notification n = b.build();
            if (Build.VERSION.SDK_INT >= 34) {
                startForeground(NOTI_ID, n, ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE);
            } else {
                startForeground(NOTI_ID, n);
            }
            foregroundStarted = true;
        } catch (Throwable t) {
            Log.w(TAG, "startForegroundSafe", t);
        }
    }

    private synchronized void attachController() {
        MediaController found = null;
        try {
            List<MediaController> list = msm.getActiveSessions(nlsComponent);
            if (list != null) {
                for (MediaController c : list) {
                    if (MUSIC_PKG.equals(c.getPackageName())) { found = c; break; }
                }
            }
        } catch (Throwable t) {
            Log.w(TAG, "getActiveSessions", t);
        }
        if (found != null && controller != null
                && found.getSessionToken().equals(controller.getSessionToken())) {
            return;
        }
        if (controller != null && callback != null) {
            try { controller.unregisterCallback(callback); } catch (Throwable ignored) {}
        }
        controller = found;
        latestState = null;
        latestStateAt = 0;
        if (controller != null) acceptState(controller.getPlaybackState());
        callback = null;
        if (controller != null) {
            callback = new MediaController.Callback() {
                @Override
                public void onMetadataChanged(MediaMetadata metadata) {
                    update(true);
                }
                @Override
                public void onPlaybackStateChanged(PlaybackState state) {
                    acceptState(state);
                    update(false);
                }
                @Override
                public void onSessionDestroyed() {
                    controller = null;
                    attachController();
                    update(true);
                }
            };
            try {
                controller.registerCallback(callback, handler);
            } catch (Throwable t) {
                Log.w(TAG, "registerCallback", t);
            }
        }
        update(true);
    }

    private void tick() {
        MediaController c = controller;
        if (c == null) {
            attachController();
            return;
        }
        // 会话可能被替换（MusicFree 重启等）
        try {
            List<MediaController> list = msm.getActiveSessions(nlsComponent);
            boolean present = false;
            if (list != null) {
                for (MediaController x : list) {
                    if (x.getSessionToken().equals(c.getSessionToken())) { present = true; break; }
                }
            }
            if (!present) { attachController(); return; }
        } catch (Throwable t) {
            attachController();
            return;
        }
        update(false);
    }

    private void control(String cmd) {
        if ("shuffle".equals(cmd)) {
            if (controller == null) attachController();
            if (controller != null) {
                controller.getTransportControls().sendCustomAction("widget_toggle_play_mode", null);
                handler.postDelayed(() -> update(true), 250);
                handler.postDelayed(() -> update(true), 1000);
            }
            return;
        }
        getSharedPreferences("mode_bridge",0).edit().putLong("wake",System.currentTimeMillis()).apply();
        if (controller == null) attachController();
        MediaController c = controller;
        if (c == null) {
            Intent launch = getPackageManager().getLaunchIntentForPackage(MUSIC_PKG);
            if (launch != null) startActivity(launch.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
            return;
        }
        try {
            MediaController.TransportControls tc = c.getTransportControls();
            if (CMD_PREV.equals(cmd)) tc.skipToPrevious();
            else if (CMD_NEXT.equals(cmd)) tc.skipToNext();
            else if (CMD_PLAY.equals(cmd)) {
                acceptState(c.getPlaybackState());
                boolean wasPlaying = latestState != null && latestState.getState() == PlaybackState.STATE_PLAYING;
                if (wasPlaying) tc.pause(); else tc.play();
                // Immediate feedback; the real session callback reconciles success or failure.
                renderControl(!wasPlaying);
            }
        } catch (Throwable t) {
            Log.w(TAG, "control", t);
        }
        handler.removeCallbacks(reconcile);
        handler.postDelayed(reconcile, 250);
        handler.postDelayed(reconcile, 900);
    }

    private void update(boolean force) {
        String mode = currentMode();
        if (!mode.equals(renderedMode)) {
            RemoteViews mv = new RemoteViews(getPackageName(), R.layout.widget);
            mv.setImageViewResource(R.id.btn_shuffle, modeIcon(mode));
            mv.setContentDescription(R.id.btn_shuffle, modeLabel(mode));
            AppWidgetManager wm = AppWidgetManager.getInstance(this);
            wm.partiallyUpdateAppWidget(wm.getAppWidgetIds(new ComponentName(this, GlassWidget.class)), mv);
            renderedMode = mode;
        }
        MediaController c = controller;
        MediaController controller = c;
        String title = null, artist = null;
        Bitmap art = null;
        boolean playing = false;

        if (controller != null) {
            try {
                MediaMetadata md = controller.getMetadata();
                if (md != null) {
                    title = str(md.getString(MediaMetadata.METADATA_KEY_DISPLAY_TITLE));
                    if (title == null) title = str(md.getString(MediaMetadata.METADATA_KEY_TITLE));
                    artist = str(md.getString(MediaMetadata.METADATA_KEY_ARTIST));
                    if (artist == null) artist = str(md.getString(MediaMetadata.METADATA_KEY_DISPLAY_SUBTITLE));
                    art = bmp(md, MediaMetadata.METADATA_KEY_ALBUM_ART);
                    if (art == null) art = bmp(md, MediaMetadata.METADATA_KEY_ART);
                    if (art == null) art = bmp(md, MediaMetadata.METADATA_KEY_DISPLAY_ICON);
                }
                acceptState(controller.getPlaybackState());
                playing = latestState != null && latestState.getState() == PlaybackState.STATE_PLAYING;
            } catch (Throwable t) {
                Log.w(TAG, "read metadata", t);
            }
        }

        boolean hasSession = controller != null && title != null && !title.isEmpty();
        if (hasSession && art == null) {
            art = MusicListener.getMusicFreeArt();
        }

        java.io.File bridgeFile = new java.io.File(getFilesDir(),"bridge-cover.jpg");
        long coverTime=bridgeFile.lastModified();
        if(false && art==null && coverTime>0) {
            if(bridgeArt==null || coverTime!=bridgeArtTime) {
                android.graphics.BitmapFactory.Options opts=new android.graphics.BitmapFactory.Options();
                opts.inJustDecodeBounds=true;
                android.graphics.BitmapFactory.decodeFile(bridgeFile.getPath(),opts);
                opts.inSampleSize=1;
                while(opts.outWidth/opts.inSampleSize>640 || opts.outHeight/opts.inSampleSize>640)opts.inSampleSize*=2;
                opts.inJustDecodeBounds=false;
                bridgeArt=android.graphics.BitmapFactory.decodeFile(bridgeFile.getPath(),opts);
                bridgeArtTime=coverTime;
            }
            art=bridgeArt;
        }
        String key = coverTime + "|" + (hasSession ? title : "") + "|" + (artist == null ? "" : artist)
                + "|" + playing + "|" + (art != null ? 1 : 0) + "|" + hasSession;
        if (!force && key.equals(lastKey)) {
            return;
        }
        if ((art == null) != (visualArt == null) || (art != null && !art.sameAs(visualArt))) {
            visualArt = art;
            artRevision++;
        }
        String visualKey = (hasSession ? title : "") + "|" + artist + "|"
                + artRevision + "|" + hasSession;
        if (visualKey.equals(lastVisualKey)) {
            renderControl(playing);
            lastKey = key;
            return;
        }
        RemoteViews views = buildViews(hasSession, title, artist, art, playing);
        try {
            AppWidgetManager awm = AppWidgetManager.getInstance(this);
            awm.updateAppWidget(new ComponentName(this, GlassWidget.class), views);
            lastKey = key;
            lastVisualKey = visualKey;
            renderedPlaying = playing;
            Log.i(TAG, "full render playing=" + playing);
        } catch (Throwable t) {
            Log.w(TAG, "updateAppWidget", t);
        }
    }

    private RemoteViews buildViews(boolean hasSession, String title, String artist,
                                   Bitmap art, boolean playing) {
        RemoteViews v = new RemoteViews(getPackageName(), R.layout.widget);

        int bgW = dp(320), bgH = dp(116);
        Bitmap bg = GlassArt.glass(hasSession ? art : null, bgW, bgH, dp(24));
        v.setImageViewBitmap(R.id.bg, bg);

        if (hasSession && art != null) {
            lastArt = art;
            Bitmap cv = GlassArt.square(GlassArt.capped(art, 320));
            v.setImageViewBitmap(R.id.cover, GlassArt.rounded(cv, dp(14)));
        } else {
            v.setImageViewResource(R.id.cover, R.drawable.cover_placeholder);
        }

        v.setTextViewText(R.id.brand, "BILIMUSIC");
        v.setTextViewText(R.id.title, hasSession ? title : "听你喜欢");
        v.setTextViewText(R.id.artist,
                hasSession ? (artist == null || artist.isEmpty() ? "未知歌手" : artist)
                           : "点击打开 BiliMusic");
        v.setImageViewResource(R.id.btn_play, playing ? R.drawable.ic_pause : R.drawable.ic_play);

        String actualMode = currentMode();
        v.setViewVisibility(R.id.btn_shuffle, android.view.View.VISIBLE);
        v.setImageViewResource(R.id.btn_shuffle, modeIcon(actualMode));
        v.setContentDescription(R.id.btn_shuffle, modeLabel(actualMode));
        v.setContentDescription(R.id.btn_play, playing ? "暂停" : "播放");
        int flags = PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE;
        v.setOnClickPendingIntent(R.id.btn_prev, PendingIntent.getService(this, 1,
                new Intent(this, GlassService.class).setAction(ACTION_CONTROL).putExtra(EXTRA_CMD, CMD_PREV), flags));
        v.setOnClickPendingIntent(R.id.btn_play, PendingIntent.getService(this, 2,
                new Intent(this, GlassService.class).setAction(ACTION_CONTROL).putExtra(EXTRA_CMD, CMD_PLAY), flags));
        v.setOnClickPendingIntent(R.id.btn_next, PendingIntent.getService(this, 3,
                new Intent(this, GlassService.class).setAction(ACTION_CONTROL).putExtra(EXTRA_CMD, CMD_NEXT), flags));

        v.setOnClickPendingIntent(R.id.btn_shuffle, PendingIntent.getService(this, 6,
            new Intent(this, GlassService.class).setAction(ACTION_CONTROL).putExtra(EXTRA_CMD,"shuffle"),flags));
        PendingIntent open;
        Intent launch = getPackageManager().getLaunchIntentForPackage(MUSIC_PKG);
        if (launch == null) launch = new Intent(this, MainActivity.class);
        open = PendingIntent.getActivity(this, 4, launch, flags);
        v.setOnClickPendingIntent(R.id.bg, open);

        return v;
    }

    private String currentMode() {
        if (controller != null && controller.getPlaybackState() != null) {
            for (PlaybackState.CustomAction action : controller.getPlaybackState().getCustomActions()) {
                if ("widget_toggle_play_mode".equals(action.getAction())) {
                    String label = action.getName().toString();
                    if (label.equals("\u968f\u673a\u64ad\u653e")) return "SHUFFLE";
                    if (label.equals("\u5355\u66f2\u5faa\u73af")) return "SINGLE";
                    return "QUEUE";
                }
            }
        }
        return "QUEUE";
    }
    private int modeIcon(String mode) {
        return "SHUFFLE".equals(mode) ? R.drawable.ic_shuffle : "SINGLE".equals(mode) ? R.drawable.ic_single : R.drawable.ic_queue;
    }
    private String modeLabel(String mode) {
        return "SHUFFLE".equals(mode) ? "随机播放" : "SINGLE".equals(mode) ? "单曲循环" : "列表循环";
    }
    private int dp(float v) {
        DisplayMetrics dm = getResources().getDisplayMetrics();
        return (int) (v * dm.density + 0.5f);
    }

    private static String str(CharSequence s) {
        if (s == null) return null;
        String t = s.toString().trim();
        return t.isEmpty() ? null : t;
    }

    private static Bitmap bmp(MediaMetadata md, String key) {
        try {
            return md.getBitmap(key);
        } catch (Throwable t) {
            return null;
        }
    }
}
