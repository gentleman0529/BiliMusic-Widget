package local.gentleman.musicfreeglass;

import android.app.Notification;
import android.content.Intent;
import android.graphics.Bitmap;
import android.graphics.drawable.BitmapDrawable;
import android.graphics.drawable.Drawable;
import android.graphics.drawable.Icon;
import android.service.notification.NotificationListenerService;
import android.service.notification.StatusBarNotification;

/**
 * 通知监听：拿到 MusicFree 通知里的封面大图（largeIcon），并在通知变化时催服务刷新。
 */
public class MusicListener extends NotificationListenerService {

    private static final String MUSIC_PKG = "local.gentleman.bilimusic";
    static MusicListener instance;

    @Override
    public void onListenerConnected() {
        instance = this;
        notifyRefresh();
    }

    @Override
    public void onListenerDisconnected() {
        instance = null;
        requestRebind(new android.content.ComponentName(this, MusicListener.class));
    }

    @Override
    public void onNotificationPosted(StatusBarNotification sbn) {
        if (sbn != null && MUSIC_PKG.equals(sbn.getPackageName())) {
            notifyRefresh();
        }
    }

    @Override
    public void onNotificationRemoved(StatusBarNotification sbn) {
        if (sbn != null && MUSIC_PKG.equals(sbn.getPackageName())) {
            notifyRefresh();
        }
    }

    private void notifyRefresh() {
        try {
            Intent i = new Intent(this, GlassService.class).setAction(GlassService.ACTION_REFRESH);
            startForegroundService(i);
        } catch (RuntimeException error) {
            android.util.Log.w("MusicListener", "refresh service unavailable", error);
        }
    }

    /** 从 MusicFree 的媒体通知里取封面大图 */
    static Bitmap getMusicFreeArt() {
        try {
            MusicListener l = instance;
            if (l == null) return null;
            StatusBarNotification[] list = l.getActiveNotifications();
            if (list == null) return null;
            for (StatusBarNotification sbn : list) {
                if (!MUSIC_PKG.equals(sbn.getPackageName())) continue;
                Notification n = sbn.getNotification();
                if (n == null) continue;
                Icon ic = n.getLargeIcon();
                if (ic == null) continue;
                Drawable d = ic.loadDrawable(l);
                if (d instanceof BitmapDrawable) {
                    return ((BitmapDrawable) d).getBitmap();
                }
            }
        } catch (Throwable ignored) {
        }
        return null;
    }
}
