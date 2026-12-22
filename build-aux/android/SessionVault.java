// SPDX-License-Identifier: GPL-3.0-or-later
package net.armatik.kitsune;

import android.app.Application;
import android.security.keystore.KeyGenParameterSpec;
import android.security.keystore.KeyProperties;
import java.io.FileOutputStream;
import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.StandardCopyOption;
import java.security.GeneralSecurityException;
import java.security.KeyStore;
import java.util.Arrays;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import javax.crypto.Cipher;
import javax.crypto.KeyGenerator;
import javax.crypto.SecretKey;
import javax.crypto.spec.GCMParameterSpec;
import org.gtk.android.GlibContext;

final class SessionVault {
    private static final String PROVIDER = "AndroidKeyStore";
    private static final String ALIAS = "kitsune.session.v1";
    private static final String TRANSFORM = "AES/GCM/NoPadding";
    private static final int IV_BYTES = 12, TAG_BYTES = 16, MAX_BYTES = 65536;
    private static final byte VERSION = 1;

    private final Application app;
    private final ExecutorService worker = Executors.newSingleThreadExecutor();

    SessionVault(Application app) { this.app = app; }

    native void bind();
    private static native void complete(int id, boolean success, byte[] result);

    // All operations share one queue, including clear following a pending save.
    private void submit(int id, String action, byte[] value) {
        worker.execute(() -> {
            byte[] result;
            try {
                Path file = app.getNoBackupFilesDir().toPath().resolve("session.bin");
                result = execute(file, action, value);
            } catch (GeneralSecurityException | IOException | RuntimeException failure) {
                GlibContext.runOnMain(() -> complete(id, false, null));
                return;
            } finally {
                if (value != null) Arrays.fill(value, (byte) 0);
            }
            GlibContext.runOnMain(() -> {
                try {
                    complete(id, true, result);
                } finally {
                    if (result != null) Arrays.fill(result, (byte) 0);
                }
            });
        });
    }

    private static byte[] execute(Path file, String action, byte[] value)
            throws IOException, GeneralSecurityException {
        if ("load".equals(action) && Files.notExists(file)) return null;
        Path pending = file.resolveSibling("session.tmp");
        if ("clear".equals(action)) {
            try {
                Files.deleteIfExists(file);
                Files.deleteIfExists(pending);
            } finally {
                KeyStore store = KeyStore.getInstance(PROVIDER);
                store.load(null);
                store.deleteEntry(ALIAS);
            }
            return null;
        }
        KeyStore store = KeyStore.getInstance(PROVIDER);
        store.load(null);
        SecretKey key = (SecretKey) store.getKey(ALIAS, null);
        Cipher cipher = Cipher.getInstance(TRANSFORM);
        if ("load".equals(action)) {
            if (key == null || Files.size(file) > MAX_BYTES + 1 + IV_BYTES + TAG_BYTES)
                throw new GeneralSecurityException();
            byte[] record = Files.readAllBytes(file);
            if (record.length <= 1 + IV_BYTES + TAG_BYTES || record[0] != VERSION)
                throw new GeneralSecurityException();
            cipher.init(Cipher.DECRYPT_MODE, key, new GCMParameterSpec(TAG_BYTES * 8, record, 1, IV_BYTES));
            cipher.updateAAD(new byte[] { VERSION });
            return cipher.doFinal(record, 1 + IV_BYTES, record.length - 1 - IV_BYTES);
        }
        if (!"save".equals(action) || value == null || value.length == 0 || value.length > MAX_BYTES)
            throw new IllegalArgumentException();
        if (key == null) {
            KeyGenerator generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, PROVIDER);
            generator.init(new KeyGenParameterSpec.Builder(ALIAS,
                    KeyProperties.PURPOSE_ENCRYPT | KeyProperties.PURPOSE_DECRYPT)
                .setKeySize(256)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .build());
            key = generator.generateKey();
        }
        cipher.init(Cipher.ENCRYPT_MODE, key);
        byte[] iv = cipher.getIV();
        if (iv.length != IV_BYTES) throw new GeneralSecurityException();
        cipher.updateAAD(new byte[] { VERSION });
        byte[] ciphertext = cipher.doFinal(value);
        try (FileOutputStream stream = new FileOutputStream(pending.toFile())) {
            stream.write(VERSION);
            stream.write(iv);
            stream.write(ciphertext);
            stream.getFD().sync();
        }
        Files.move(pending, file, StandardCopyOption.ATOMIC_MOVE, StandardCopyOption.REPLACE_EXISTING);
        return null;
    }
}
