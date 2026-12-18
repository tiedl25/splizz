package de.tmc.splizz;

import android.app.Activity;
import android.content.Intent;
import android.graphics.BitmapFactory;
import android.net.Uri;
import android.os.Bundle;
import android.provider.OpenableColumns;
import android.widget.TextView;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.HashSet;
import java.util.List;
import java.util.Set;
import java.util.zip.ZipInputStream;

public class ShareReceiverActivity extends Activity {
    @Override
    public void onCreate(Bundle state) {
        super.onCreate(state);
        TextView result = new TextView(this);
        result.setTextSize(20);
        result.setPadding(24, 80, 24, 24);
        setContentView(result);
        try {
            result.setText(verifyShare());
        } catch (Exception error) {
            result.setText("Share verification failed: " + error.getMessage());
        }
    }

    @SuppressWarnings("deprecation")
    private String verifyShare() throws IOException {
        var intent = getIntent();
        List<Uri> files = new ArrayList<>();
        if (Intent.ACTION_SEND_MULTIPLE.equals(intent.getAction())) {
            List<Uri> streams = intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM);
            if (streams != null) files.addAll(streams);
        } else {
            Uri stream = intent.getParcelableExtra(Intent.EXTRA_STREAM);
            if (stream != null) files.add(stream);
        }
        Set<String> names = new HashSet<>();
        for (Uri file : files) {
            try (var cursor = getContentResolver().query(file,
                    new String[]{OpenableColumns.DISPLAY_NAME}, null, null, null);
                 var data = getContentResolver().openInputStream(file)) {
                if (cursor == null || !cursor.moveToFirst() || data == null) {
                    throw new IOException("Unable to read a shared attachment");
                }
                String name = cursor.getString(0);
                names.add(name);
                if ("Payoff.png".equals(name) || "Transactions.png".equals(name)) {
                    var image = BitmapFactory.decodeStream(data);
                    if (image == null || image.getWidth() == 0 || image.getHeight() == 0) {
                        throw new IOException("Could not decode " + name);
                    }
                    image.recycle();
                } else if ("Transactions.xlsx".equals(name)) {
                    boolean foundDinner = false;
                    boolean foundSheet = false;
                    try (var workbook = new ZipInputStream(data)) {
                        for (var entry = workbook.getNextEntry(); entry != null; entry = workbook.getNextEntry()) {
                            if ("xl/worksheets/sheet1.xml".equals(entry.getName())) {
                                foundSheet = true;
                            }
                            if ("xl/sharedStrings.xml".equals(entry.getName())) {
                                foundDinner = new String(workbook.readAllBytes(), StandardCharsets.UTF_8)
                                        .contains("Emulator dinner");
                            }
                        }
                    }
                    if (!foundSheet || !foundDinner) {
                        throw new IOException("The workbook is missing the fixture expense");
                    }
                }
            }
        }
        if (files.size() != 3 || !names.equals(Set.of("Payoff.png", "Transactions.png", "Transactions.xlsx"))) {
            throw new IOException("Unexpected attachments: " + names);
        }
        return "Verified two PNGs and the Excel workbook";
    }
}
