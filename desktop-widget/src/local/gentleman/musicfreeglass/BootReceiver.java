package local.gentleman.musicfreeglass;

import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;

/** 开机后尝试拉起前台服务（失败则等用户打开一次 App）。 */
public class BootReceiver extends BroadcastReceiver {
    @Override
    public void onReceive(Context context, Intent intent) {
        GlassWidget.ensureService(context);
    }
}
