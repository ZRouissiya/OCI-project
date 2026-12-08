package com.bdcc.notification_service.listeners;

import org.junit.jupiter.api.Test;

import java.util.UUID;

import static org.assertj.core.api.Assertions.assertThat;

class ProcessedEventsTest {

    @Test
    void ignoresAnEventAlreadyProcessed() {
        ProcessedEvents events = new ProcessedEvents(10);
        UUID id = UUID.randomUUID();

        assertThat(events.firstTime(id)).isTrue();
        assertThat(events.firstTime(id)).isFalse();
    }

    @Test
    void forgetsTheOldestEventsBeyondCapacity() {
        ProcessedEvents events = new ProcessedEvents(2);
        UUID first = UUID.randomUUID();

        events.firstTime(first);
        events.firstTime(UUID.randomUUID());
        events.firstTime(UUID.randomUUID());

        assertThat(events.firstTime(first)).isTrue();
    }
}
