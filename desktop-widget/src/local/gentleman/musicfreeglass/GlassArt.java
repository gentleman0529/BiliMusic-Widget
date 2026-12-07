package local.gentleman.musicfreeglass;

import android.graphics.Bitmap;
import android.graphics.Canvas;
import android.graphics.LinearGradient;
import android.graphics.Paint;
import android.graphics.Path;
import android.graphics.RectF;
import android.graphics.Shader;


/** 生成圆角封面与封面柔焦卡片背景 */
public final class GlassArt {


    private GlassArt() {}

    public static Bitmap rounded(Bitmap src, float radius) {
        if (src == null) return null;
        int w = src.getWidth(), h = src.getHeight();
        Bitmap out = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888);
        Canvas c = new Canvas(out);
        Path path = new Path();
        path.addRoundRect(new RectF(0, 0, w, h), radius, radius, Path.Direction.CW);
        c.clipPath(path);
        Paint p = new Paint(Paint.ANTI_ALIAS_FLAG | Paint.FILTER_BITMAP_FLAG);
        c.drawBitmap(src, 0, 0, p);
        return out;
    }

    /** 限制最大边长，避免 RemoteViews 传输超大位图 */
    public static Bitmap capped(Bitmap src, int max) {
        if (src == null) return null;
        int w = src.getWidth(), h = src.getHeight();
        int m = Math.max(w, h);
        if (m <= max) return src;
        float k = max / (float) m;
        return Bitmap.createScaledBitmap(src, Math.round(w * k), Math.round(h * k), true);
    }

    public static Bitmap square(Bitmap src) {
        if (src == null) return null;
        int w = src.getWidth(), h = src.getHeight();
        int s = Math.min(w, h);
        return Bitmap.createBitmap(src, (w - s) / 2, (h - s) / 2, s, s);
    }

    /**
     * 毛玻璃卡片：模糊封面打底 + 自适应蒙层 + 柔和高光。
     * 底色保持半透明，桌面壁纸会透出来，模拟半透明磨砂质感（不实时模糊壁纸）。
     */
    public static Bitmap glass(Bitmap cover, int w, int h, float radius) {
        Bitmap out = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888);
        Canvas c = new Canvas(out);
        RectF box = new RectF(0, 0, w, h);
        Path clip = new Path();
        clip.addRoundRect(box, radius, radius, Path.Direction.CW);
        c.clipPath(clip);

        Paint p = new Paint(Paint.ANTI_ALIAS_FLAG | Paint.FILTER_BITMAP_FLAG | Paint.DITHER_FLAG);

        if (cover != null) {
            // 1) 模糊后的封面铺满卡片（保留 alpha -> 半透）
            Bitmap blurred = blurCover(cover, w, h);
            p.setAlpha(210);
            c.drawBitmap(blurred, null, box, p);
            p.setAlpha(255);

            // 2) 自适应蒙层：亮封面压暗、暗封面提亮，保证文字可读
            int lum = avgLum(blurred);
            int scrim = lum > 170 ? 0x8A000000 : (lum > 120 ? 0x72000000 : 0x4E101014);
            c.drawColor(scrim);
        } else {
            // 无封面：半透明深色玻璃，壁纸透出
            c.drawColor(0x7A14161C);
        }

        // Quiet satin finish: one broad highlight and a single soft border.
        Paint hl = new Paint(Paint.ANTI_ALIAS_FLAG | Paint.DITHER_FLAG);
        hl.setShader(new LinearGradient(0, 0, w, h, 0x16FFFFFF, 0x00000000, Shader.TileMode.CLAMP));
        c.drawRect(box, hl);
        Paint st = new Paint(Paint.ANTI_ALIAS_FLAG);
        st.setStyle(Paint.Style.STROKE);
        st.setStrokeWidth(1.2f);
        st.setColor(0x28FFFFFF);
        c.drawRoundRect(new RectF(1, 1, w - 1, h - 1), radius, radius, st);

        return out;
    }

    /** 封面 -> 低分辨率多次盒式模糊 -> 放大到卡片尺寸 */
    private static Bitmap blurCover(Bitmap cover, int outW, int outH) {
        // Crop the central square before downsampling; never stretch tall covers.
        Bitmap crop = square(cover);
        Bitmap small = Bitmap.createScaledBitmap(crop, 80, 80, true);
        small = boxBlur(small, 12, 3);
        Bitmap out = Bitmap.createBitmap(outW, outH, Bitmap.Config.ARGB_8888);
        Canvas c = new Canvas(out);
        Paint p = new Paint(Paint.ANTI_ALIAS_FLAG | Paint.FILTER_BITMAP_FLAG | Paint.DITHER_FLAG);
        c.drawBitmap(small, null, new RectF(0, 0, outW, outH), p);
        return out;
    }

    /** 可分离盒式模糊（近似高斯） */
    private static Bitmap boxBlur(Bitmap src, int radius, int passes) {
        int w = src.getWidth(), h = src.getHeight();
        int[] px = new int[w * h];
        src.getPixels(px, 0, w, 0, 0, w, h);
        for (int i = 0; i < passes; i++) {
            blurAxis(px, w, h, radius, true);
            blurAxis(px, w, h, radius, false);
        }
        Bitmap out = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888);
        out.setPixels(px, 0, w, 0, 0, w, h);
        return out;
    }

    private static void blurAxis(int[] px, int w, int h, int r, boolean horizontal) {
        int outer = horizontal ? h : w;
        int inner = horizontal ? w : h;
        int win = r * 2 + 1;
        // Read an immutable source for the entire pass. In-place writes corrupt
        // the sliding subtraction and used to produce visible colored stripes.
        int[] source = px.clone();
        for (int o = 0; o < outer; o++) {
            long sr = 0, sg = 0, sb = 0, sa = 0;
            for (int i = -r; i <= r; i++) {
                int c = source[index(horizontal, o, clamp(i, inner), w)];
                sa += (c >>> 24); sr += (c >> 16) & 255; sg += (c >> 8) & 255; sb += c & 255;
            }
            for (int i = 0; i < inner; i++) {
                px[index(horizontal, o, i, w)] =
                        ((int)(sa / win) << 24) | ((int)(sr / win) << 16)
                        | ((int)(sg / win) << 8) | (int)(sb / win);
                int ca = source[index(horizontal, o, clamp(i + r + 1, inner), w)];
                int cr = source[index(horizontal, o, clamp(i - r, inner), w)];
                sa += (ca >>> 24) - (cr >>> 24);
                sr += ((ca >> 16) & 255) - ((cr >> 16) & 255);
                sg += ((ca >> 8) & 255) - ((cr >> 8) & 255);
                sb += (ca & 255) - (cr & 255);
            }
        }
    }

    private static int index(boolean horizontal, int o, int i, int width) {
        return horizontal ? o * width + i : i * width + o;
    }

    private static int clamp(int v, int max) {
        return v < 0 ? 0 : (v >= max ? max - 1 : v);
    }

    private static int avgLum(Bitmap b) {
        int w = b.getWidth(), h = b.getHeight();
        int step = Math.max(1, Math.min(w, h) / 16);
        long sum = 0, n = 0;
        for (int y = 0; y < h; y += step) {
            for (int x = 0; x < w; x += step) {
                int c = b.getPixel(x, y);
                sum += (int) (0.299 * ((c >> 16) & 0xFF) + 0.587 * ((c >> 8) & 0xFF) + 0.114 * (c & 0xFF));
                n++;
            }
        }
        return n == 0 ? 0 : (int) (sum / n);
    }

}
