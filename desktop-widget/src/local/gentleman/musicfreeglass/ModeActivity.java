package local.gentleman.musicfreeglass;
import android.app.Activity;
import android.os.Bundle;
import android.content.Intent;
public final class ModeActivity extends Activity {
    public void onCreate(Bundle state) {
        super.onCreate(state);
        getSharedPreferences("mode_bridge",0).edit().putLong("command",System.currentTimeMillis()).putBoolean("returnHome",true).apply();
        Intent launch=getPackageManager().getLaunchIntentForPackage("fun.upup.musicfree");
        if(launch!=null) startActivity(launch);
        finish();
    }
}
