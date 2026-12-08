package com.bdcc.notification_service.listeners;

import org.springframework.beans.factory.annotation.Value;
import org.springframework.stereotype.Component;

import java.util.LinkedHashMap;
import java.util.Map;
import java.util.UUID;

@Component
public class ProcessedEvents {

    private final Map<UUID, Boolean> seen;

    public ProcessedEvents(@Value("${app.dedup.capacity:10000}") int capacity) {
        this.seen = new LinkedHashMap<>(256, 0.75f, false) {
            @Override
            protected boolean removeEldestEntry(Map.Entry<UUID, Boolean> eldest) {
                return size() > capacity;
            }
        };
    }

    public synchronized boolean firstTime(UUID eventId) {
        return eventId == null || seen.putIfAbsent(eventId, Boolean.TRUE) == null;
    }
}
