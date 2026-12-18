package de.tmc.splizz;

import android.content.ContentValues;
import android.content.Context;
import android.net.Uri;
import android.provider.MediaStore;
import androidx.test.platform.app.InstrumentationRegistry;
import org.junit.Test;
import org.junit.runner.RunWith;
import org.junit.runners.Parameterized;
import pl.leancode.patrol.PatrolJUnitRunner;

@RunWith(Parameterized.class)
public class MainActivityTest {
    private final String dartTestName;

    public MainActivityTest(String dartTestName) {
        this.dartTestName = dartTestName;
    }

    @Parameterized.Parameters(name = "{0}")
    public static Object[] testCases() {
        var runner = (PatrolJUnitRunner) InstrumentationRegistry.getInstrumentation();
        assertIsolatedApp(runner.getTargetContext());
        runner.setUp(MainActivity.class);
        runner.waitForPatrolAppService();
        return runner.listDartTests();
    }

    @Test
    public void runDartTest() throws Exception {
        var runner = (PatrolJUnitRunner) InstrumentationRegistry.getInstrumentation();
        Context app = runner.getTargetContext();
        if (!dartTestName.startsWith("photo_test ")) {
            runner.runDartTest(dartTestName);
            return;
        }
        // The app owns this MediaStore row. Other emulator photos are untouched.
        var photos = app.getContentResolver();
        var values = new ContentValues();
        values.put(MediaStore.Images.Media.DISPLAY_NAME, "splizz-device-fixture.jpg");
        values.put(MediaStore.Images.Media.MIME_TYPE, "image/jpeg");
        values.put(MediaStore.Images.Media.RELATIVE_PATH, "Pictures/Downloads");
        values.put(MediaStore.Images.Media.DATE_TAKEN, System.currentTimeMillis());
        values.put(MediaStore.Images.Media.IS_PENDING, 1);
        Uri fixture = photos.insert(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, values);
        if (fixture == null) throw new IllegalStateException("Could not seed the photo picker");
        try {
            try (var source = app.getAssets().open("flutter_assets/images/image_1.jpg");
                 var destination = photos.openOutputStream(fixture)) {
                if (destination == null) throw new IllegalStateException("Could not open photo fixture");
                byte[] buffer = new byte[8192];
                int size;
                while ((size = source.read(buffer)) != -1) {
                    destination.write(buffer, 0, size);
                }
            }
            values.clear();
            values.put(MediaStore.Images.Media.IS_PENDING, 0);
            photos.update(fixture, values, null, null);
            runner.runDartTest(dartTestName);
        } finally {
            photos.delete(fixture, null, null);
        }
    }

    private static void assertIsolatedApp(Context app) {
        if (!app.getPackageName().equals("de.tmc.splizz.devicecheck")) {
            throw new IllegalStateException("Use SPLIZZ_DEVICE_TEST=1 to run against the test app.");
        }
    }
}
