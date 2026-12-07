package local.gentleman.musicfreeglass;

import android.app.Activity;
import android.appwidget.AppWidgetManager;
import android.content.ComponentName;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.graphics.Color;
import android.graphics.drawable.GradientDrawable;
import android.os.Build;
import android.os.Bundle;
import android.provider.Settings;
import android.text.TextUtils;
import android.view.Gravity;
import android.view.View;
import android.view.Window;
import android.widget.Button;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;

/** 设置页：检查通知使用权、启动前台服务、把组件钉到桌面。 */
public class MainActivity extends Activity {

    private TextView status;

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        Window w = getWindow();
        w.setStatusBarColor(0xFF101014);
        w.setNavigationBarColor(0xFF101014);

        LinearLayout root = new LinearLayout(this);
        root.setOrientation(LinearLayout.VERTICAL);
        root.setPadding(dp(22), dp(26), dp(22), dp(22));
        root.setBackgroundColor(0xFF101014);

        TextView title = tv("BiliMusic 毛玻璃", 24, Color.WHITE, true);
        root.addView(title);
        TextView sub = tv("实时同步 BiliMusic 播放状态到桌面组件", 13, 0xFFB0B6C4, false);
        sub.setPadding(0, dp(6), 0, dp(18));
        root.addView(sub);

        status = tv("", 14, 0xFFD7DBE6, false);
        status.setPadding(0, 0, 0, dp(18));
        root.addView(status);

        root.addView(btn("① 开启通知使用权（读取封面）", v ->
                startActivity(new Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS))));
        root.addView(btn("② 启动 / 重启同步服务", v -> {
            GlassWidget.ensureService(this);
            toast("服务已启动");
        }));
        root.addView(btn("③ 把组件添加到桌面", v -> pinWidget()));
        root.addView(btn("打开 BiliMusic", v -> {
            Intent i = getPackageManager().getLaunchIntentForPackage("local.gentleman.bilimusic");
            if (i != null) startActivity(i);
        }));

        ScrollView sv = new ScrollView(this);
        sv.addView(root);
        setContentView(sv);

        // 打开即拉起服务
        GlassWidget.ensureService(this);
    }

    @Override
    protected void onResume() {
        super.onResume();
        refreshStatus();
    }

    private void refreshStatus() {
        boolean nls = nlsGranted();
        status.setText("状态：\n"
                + "· 通知使用权：" + (nls ? "已开启 ✓" : "未开启 ✗（点第①步授权）") + "\n"
                + "· BiliMusic：已安装 ✓\n"
                + "· 用法：按①→②→③各点一次即可");
    }

    private boolean nlsGranted() {
        String flat = Settings.Secure.getString(getContentResolver(), "enabled_notification_listeners");
        if (TextUtils.isEmpty(flat)) return false;
        ComponentName cn = new ComponentName(this, MusicListener.class);
        String a = cn.flattenToString(), b = cn.flattenToShortString();
        return flat.contains(a) || flat.contains(b);
    }

    private void pinWidget() {
        AppWidgetManager awm = AppWidgetManager.getInstance(this);
        ComponentName cn = new ComponentName(this, GlassWidget.class);
        if (awm.isRequestPinAppWidgetSupported()) {
            awm.requestPinAppWidget(cn, null, null);
        } else {
            toast("当前桌面不支持，请长按桌面→小组件手动添加");
        }
    }

    private TextView tv(String s, float sp, int color, boolean bold) {
        TextView t = new TextView(this);
        t.setText(s);
        t.setTextSize(sp);
        t.setTextColor(color);
        if (bold) t.setTypeface(android.graphics.Typeface.DEFAULT_BOLD);
        return t;
    }

    private Button btn(String s, View.OnClickListener l) {
        Button b = new Button(this);
        b.setText(s);
        b.setAllCaps(false);
        b.setTextColor(Color.WHITE);
        b.setTextSize(15);
        GradientDrawable g = new GradientDrawable();
        g.setColor(0xFF262A33);
        g.setCornerRadius(dp(12));
        b.setBackground(g);
        b.setOnClickListener(l);
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT, dp(52));
        lp.topMargin = dp(10);
        b.setLayoutParams(lp);
        b.setGravity(Gravity.CENTER);
        return b;
    }

    private void toast(String s) {
        android.widget.Toast.makeText(this, s, android.widget.Toast.LENGTH_SHORT).show();
    }

    private int dp(float v) {
        return (int) (v * getResources().getDisplayMetrics().density + 0.5f);
    }
}
