package com.xd.xdial.android;

import java.time.LocalDate;

final class UpdateReminder {
    private UpdateReminder() {}

    static boolean snoozed(String laterDate, LocalDate today) {
        return today.toString().equals(laterDate);
    }
}
