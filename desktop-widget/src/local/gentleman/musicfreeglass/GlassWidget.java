package local.gentleman.musicfreeglass;

import android.appwidget.AppWidgetManager;
import android.appwidget.AppWidgetProvider;
import android.content.Context;
import android.content.Intent;

/** 组件宿主：更新时确保前台服务在跑，由服务负责渲染。 */
public class GlassWidget extends AppWidgetProvider {

    @Override
    public void onUpdate(Context context, AppWidgetManager appWidgetManager, int[] appWidgetIds) {
        ensureService(context);
    }

    @Override
    public void onEnabled(Context context) {
        ensureService(context);
    }

    @Override
    public void onAppWidgetOptionsChanged(Context context, AppWidgetManager appWidgetManager,
                                          int appWidgetId, android.os.Bundle newOptions) {
        ensureService(context);
    }

    static void ensureService(Context context) {
        try {
            Intent i = new Intent(context, GlassService.class).setAction(GlassService.ACTION_REFRESH);
            if (android.os.Build.VERSION.SDK_INT >= 26) {
                context.startForegroundService(i);
            } else {
                context.startService(i);
            }
        } catch (Throwable ignored) {
        }
    }
}
