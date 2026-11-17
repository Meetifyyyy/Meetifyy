package app.meetifyy;

import android.app.Activity;
import android.graphics.Bitmap;
import android.graphics.Canvas;
import android.graphics.Paint;
import android.graphics.PixelFormat;
import android.graphics.Rect;
import android.os.Build;
import android.os.Handler;
import android.os.SystemClock;
import android.util.Log;
import android.view.Choreographer;
import android.view.PixelCopy;
import android.view.SurfaceHolder;
import android.view.SurfaceView;
import android.view.View;
import android.view.ViewGroup;
import android.view.Window;
import android.widget.FrameLayout;

/**
 * The page's last frame, put back over the page on a return until the WebView
 * has painted it again.
 *
 * A WebView that has been in the background for more than about ten seconds
 * has lost what it drew, and it only starts painting again once it draws, so
 * the first frames after a return are its bare background: the white "flash"
 * between Android's snapshot of the app and the page (measured on the I2208,
 * 2026-11-17: ~0.2 s after 15-60 s away, ~0.4 s after 2 minutes, 0.85-1.3 s
 * after 6). Holding the window's draw hid only part of it, and the held
 * snapshot took the user's taps.
 *
 * So the window draws at once, and this covers it:
 *
 * - capture(): as the activity pauses, the window is copied (PixelCopy) into
 *   a bitmap. 16 bits a pixel, about 5 MB on a 1080 x 2408 screen, kept only
 *   until the return it is for.
 * - show(): on a return that has likely lost the drawing, that frame is drawn
 *   into a SurfaceView placed above the window. Its first frame is drawn
 *   before the window's (surfaceRedrawNeeded), so the snapshot gives way to
 *   the same picture. It takes no touches: taps reach the live page beneath,
 *   and the first touch takes the cover off (MainActivity.dispatchTouchEvent),
 *   so what the finger does shows at once.
 * - The window itself (which a SurfaceView above it is not part of) is copied
 *   every other frame at a small size and compared with the saved frame. The
 *   cover goes once the live page matches it, or has settled on something else
 *   (new content since), or after COVER_MAX_MS whatever happens.
 *
 * Measured with it on the I2208: no white frame after 15 s, 2 minutes or a
 * low-memory trim away (6 minutes: none, where there had been 0.85-1.3 s);
 * the cover came off after 0.3-1.1 s.
 *
 * Android 8 (API 26) and later: PixelCopy from a window starts there. Below
 * that nothing is captured and a return is as it always was.
 */
final class ReturnCover {

    private static final String TAG = "MeetifyyResume";
    /** The longest the cover stays, whatever the page shows. */
    private static final long COVER_MAX_MS = 2000L;
    /** The size the live window and the saved frame are compared at. */
    private static final int SAMPLE_W = 54;
    private static final int SAMPLE_H = 120;
    /** Mean difference per colour channel (0-255) under which the page is the saved frame again. */
    private static final double MATCH_DIFF = 6.0;
    /** Mean difference between two samples under which the page is not changing. */
    private static final double STILL_DIFF = 1.5;
    /** Consecutive unchanging samples (two frames apart) that count as settled. */
    private static final int STILL_SAMPLES = 5;

    private static final Paint FILTER = new Paint(Paint.FILTER_BITMAP_FLAG);

    private final Activity activity;
    private final Handler handler;
    private final boolean log;

    /** A captured frame, and the same frame at the comparison size (SAMPLE_W x SAMPLE_H). */
    static final class Frame {
        final Bitmap picture;
        final int[] sample;

        Frame(Bitmap picture, int[] sample) {
            this.picture = picture;
            this.sample = sample;
        }
    }

    /** The frame captured at the last pause, or null. */
    private Frame saved = null;
    /** Bumped on every capture, so a copy that lands late cannot replace a newer one. */
    private int captureGeneration = 0;
    private SurfaceView cover = null;
    /** The picture the cover shows, freed when the cover goes. */
    private Bitmap coverPicture = null;
    private long shownAt = 0;

    ReturnCover(Activity activity, Handler handler, boolean log) {
        this.activity = activity;
        this.handler = handler;
        this.log = log;
    }

    static boolean supported() {
        return Build.VERSION.SDK_INT >= Build.VERSION_CODES.O;
    }

    boolean isShowing() {
        return cover != null;
    }

    /** Copies the window as it is now; called as the activity pauses. */
    void capture(Window window) {
        if (!supported() || window == null || cover != null) return;
        final View decor = window.peekDecorView();
        if (decor == null || decor.getWidth() == 0 || decor.getHeight() == 0) return;
        final Bitmap target;
        try {
            target = Bitmap.createBitmap(decor.getWidth(), decor.getHeight(), Bitmap.Config.RGB_565);
        } catch (OutOfMemoryError e) {
            replaceSaved(null);
            return;
        }
        final int generation = ++captureGeneration;
        try {
            PixelCopy.request(window, target, result -> {
                if (generation != captureGeneration || result != PixelCopy.SUCCESS) {
                    release(target);
                    if (generation == captureGeneration) replaceSaved(null);
                    return;
                }
                // Scaled down now, as the app leaves, not on the return.
                final Bitmap small = Bitmap.createScaledBitmap(target, SAMPLE_W, SAMPLE_H, true);
                final int[] sample = pixels(small);
                release(small);
                replaceSaved(new Frame(target, sample));
            }, handler);
        } catch (IllegalArgumentException e) {
            // The window has no surface to copy from (already hidden).
            release(target);
            replaceSaved(null);
        }
    }

    /**
     * Frees a frame's pixels at once rather than whenever the garbage collector
     * runs, which a backgrounded app rarely does: frames left to it piled up,
     * one per time the app was left (10-20 MB more in the background than
     * without the cover, measured 2026-11-17, against the ~5 MB of one frame).
     */
    private static void release(Bitmap bitmap) {
        if (bitmap != null && !bitmap.isRecycled()) bitmap.recycle();
    }

    private void replaceSaved(Frame frame) {
        if (saved != null && (frame == null || saved.picture != frame.picture)) release(saved.picture);
        saved = frame;
    }

    /** Drops the saved frame: the return it was for did not need it. */
    void discard() {
        captureGeneration++;
        replaceSaved(null);
    }

    /**
     * Hands the saved frame over, for the activity that replaces this one when
     * the WebView's renderer is lost in the background (MainActivity.onRendererLost):
     * the page is loaded again behind it, and the return is covered the same way.
     */
    Frame take() {
        captureGeneration++;
        final Frame frame = saved;
        saved = null;
        return frame;
    }

    /** Takes a frame captured by the activity this one replaced (see take). */
    void adopt(Frame frame) {
        if (frame == null) return;
        if (cover != null) {
            release(frame.picture);
            return;
        }
        replaceSaved(frame);
    }

    /**
     * Puts the saved frame over the page and starts watching for the page to
     * paint. Returns false, and does nothing, when there is no frame to show.
     */
    boolean show(Window window) {
        if (!supported() || saved == null || cover != null || window == null) return false;
        final View decorView = window.peekDecorView();
        if (!(decorView instanceof ViewGroup)) return false;
        final ViewGroup decor = (ViewGroup) decorView;
        final Bitmap picture = saved.picture;
        final int[] reference = saved.sample;
        saved = null;

        final SurfaceView view = new SurfaceView(activity);
        view.setZOrderOnTop(true);
        view.getHolder().setFormat(PixelFormat.OPAQUE);
        view.setClickable(false);
        view.setFocusable(false);
        view.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS);
        view.getHolder().addCallback(new SurfaceHolder.Callback2() {
            @Override
            public void surfaceCreated(SurfaceHolder holder) {
                paint(holder, picture);
            }

            @Override
            public void surfaceChanged(SurfaceHolder holder, int format, int width, int height) {
                paint(holder, picture);
            }

            @Override
            public void surfaceRedrawNeeded(SurfaceHolder holder) {
                paint(holder, picture);
            }

            @Override
            public void surfaceDestroyed(SurfaceHolder holder) {
                // Nothing held on the surface.
            }
        });
        decor.addView(view, new FrameLayout.LayoutParams(
            ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT));
        cover = view;
        coverPicture = picture;
        shownAt = SystemClock.uptimeMillis();
        watch(window, view, reference);
        return true;
    }

    /** Takes the cover off now (the app is leaving again, or being destroyed). */
    void dismiss(String why) {
        final SurfaceView view = cover;
        if (view == null) return;
        cover = null;
        if (log) Log.i(TAG, "cover removed: " + why + " after " + (SystemClock.uptimeMillis() - shownAt) + "ms");
        final ViewGroup parent = view.getParent() instanceof ViewGroup ? (ViewGroup) view.getParent() : null;
        if (parent != null) parent.removeView(view);
        // Each paint posts its frame synchronously, so nothing still reads it.
        release(coverPicture);
        coverPicture = null;
    }

    private static void paint(SurfaceHolder holder, Bitmap picture) {
        if (picture.isRecycled()) return;
        final Canvas canvas = Build.VERSION.SDK_INT >= Build.VERSION_CODES.O
            ? holder.lockHardwareCanvas()
            : holder.lockCanvas();
        if (canvas == null) return;
        try {
            canvas.drawBitmap(picture, null, new Rect(0, 0, canvas.getWidth(), canvas.getHeight()), FILTER);
        } finally {
            holder.unlockCanvasAndPost(canvas);
        }
    }

    /**
     * Compares the live window with the saved frame every other frame until
     * the page is back (or has settled on something new), then takes the cover
     * off. One PixelCopy at a time; each is a small, scaled read of the window.
     */
    private void watch(Window window, SurfaceView view, int[] reference) {
        final double referenceSpread = spread(reference);
        final Bitmap sample = Bitmap.createBitmap(SAMPLE_W, SAMPLE_H, Bitmap.Config.ARGB_8888);
        final int[][] previous = { null };
        final int[] still = { 0 };
        final int[] samples = { 0 };
        final int[] frames = { 0 };

        final Choreographer.FrameCallback[] tick = { null };
        tick[0] = frameTimeNanos -> {
            if (cover != view) return;
            if (SystemClock.uptimeMillis() - shownAt >= COVER_MAX_MS) {
                dismiss("page not back in time (" + samples[0] + " samples)");
                return;
            }
            // Every other frame, and never two copies in flight.
            if ((frames[0]++ & 1) == 1) {
                Choreographer.getInstance().postFrameCallback(tick[0]);
                return;
            }
            try {
                PixelCopy.request(window, sample, result -> {
                    if (cover != view) return;
                    if (result == PixelCopy.SUCCESS) {
                        samples[0]++;
                        final int[] live = pixels(sample);
                        if (difference(live, reference) < MATCH_DIFF) {
                            dismiss("page painted (" + samples[0] + " samples)");
                            return;
                        }
                        // Not blank, and not changing: the page has painted something
                        // other than the saved frame (it changed while away).
                        final boolean blank = spread(live) < Math.max(5.0, referenceSpread * 0.4);
                        if (!blank && previous[0] != null && difference(live, previous[0]) < STILL_DIFF) {
                            if (++still[0] >= STILL_SAMPLES) {
                                dismiss("page painted, changed since (" + samples[0] + " samples)");
                                return;
                            }
                        } else {
                            still[0] = 0;
                        }
                        previous[0] = live;
                    }
                    Choreographer.getInstance().postFrameCallback(tick[0]);
                }, handler);
            } catch (IllegalArgumentException e) {
                // No surface yet; try again next frame.
                Choreographer.getInstance().postFrameCallback(tick[0]);
            }
        };
        Choreographer.getInstance().postFrameCallback(tick[0]);
    }

    private static int[] pixels(Bitmap bitmap) {
        final int[] out = new int[bitmap.getWidth() * bitmap.getHeight()];
        bitmap.getPixels(out, 0, bitmap.getWidth(), 0, 0, bitmap.getWidth(), bitmap.getHeight());
        return out;
    }

    /** Mean absolute difference per colour channel, 0-255. */
    private static double difference(int[] a, int[] b) {
        long sum = 0;
        for (int i = 0; i < a.length; i++) {
            final int x = a[i];
            final int y = b[i];
            sum += Math.abs(((x >> 16) & 0xff) - ((y >> 16) & 0xff))
                + Math.abs(((x >> 8) & 0xff) - ((y >> 8) & 0xff))
                + Math.abs((x & 0xff) - (y & 0xff));
        }
        return sum / (3.0 * a.length);
    }

    /** Standard deviation of luminance, 0-255: near zero for a blank page. */
    private static double spread(int[] a) {
        double sum = 0;
        double sumSq = 0;
        for (int p : a) {
            final double l = 0.299 * ((p >> 16) & 0xff) + 0.587 * ((p >> 8) & 0xff) + 0.114 * (p & 0xff);
            sum += l;
            sumSq += l * l;
        }
        final double mean = sum / a.length;
        return Math.sqrt(Math.max(0, sumSq / a.length - mean * mean));
    }
}
