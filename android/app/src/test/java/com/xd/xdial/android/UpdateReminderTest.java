package com.xd.xdial.android;

import java.time.LocalDate;

public final class UpdateReminderTest {
    public static void main(String[] args) {
        LocalDate today = LocalDate.of(2026, 12, 31);
        if (UpdateReminder.snoozed("", today)) throw new AssertionError("first launch");
        if (!UpdateReminder.snoozed(today.toString(), today)) throw new AssertionError("same day");
        if (UpdateReminder.snoozed(today.toString(), today.plusDays(1))) throw new AssertionError("next day");
    }
}
