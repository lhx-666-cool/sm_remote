package dev.smremote.sm_remote;

import android.os.ParcelFileDescriptor;

interface IUpdateInstaller {
    // Shizuku's reserved destroy transaction.
    void destroy() = 16777114;
    boolean install(in ParcelFileDescriptor apk, long size) = 1;
}
