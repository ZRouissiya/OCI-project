package com.bdcc.transaction_service.services;

import com.bdcc.transaction_service.config.KafkaConfig;
import com.bdcc.transaction_service.dtos.TransactionDTO;
import com.bdcc.transaction_service.entities.OutboxEvent;
import com.bdcc.transaction_service.entities.Transaction;
import com.bdcc.transaction_service.enums.TransactionStatus;
import com.bdcc.transaction_service.events.TransactionCreatedEvent;
import com.bdcc.transaction_service.exceptions.TransactionNotFoundException;
import com.bdcc.transaction_service.mappers.TransactionMapper;
import com.bdcc.transaction_service.repositories.OutboxEventRepository;
import com.bdcc.transaction_service.repositories.TransactionRepository;

import com.fasterxml.jackson.core.JsonProcessingException;
import com.fasterxml.jackson.databind.ObjectMapper;

import lombok.RequiredArgsConstructor;

import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.util.UUID;

@Service
@RequiredArgsConstructor
public class PaymentLedger {

    private final TransactionRepository repository;
    private final OutboxEventRepository outbox;
    private final TransactionMapper mapper;
    private final ObjectMapper objectMapper;

    @Transactional
    public Transaction savePending(Transaction transaction) {
        transaction.setStatus(TransactionStatus.PENDING);
        return repository.saveAndFlush(transaction);
    }

    @Transactional
    public TransactionDTO complete(UUID id) {
        Transaction transaction = find(id);
        if (transaction.getStatus() != TransactionStatus.COMPLETED) {
            transaction.setStatus(TransactionStatus.COMPLETED);
            repository.saveAndFlush(transaction);
            outbox.save(eventFor(transaction));
        }
        return mapper.toDTO(transaction);
    }

    @Transactional
    public void fail(UUID id) {
        Transaction transaction = find(id);
        if (transaction.getStatus() == TransactionStatus.PENDING) {
            transaction.setStatus(TransactionStatus.FAILED);
            repository.save(transaction);
        }
    }

    private Transaction find(UUID id) {
        return repository.findById(id)
                .orElseThrow(() -> new TransactionNotFoundException(id));
    }

    private OutboxEvent eventFor(Transaction transaction) {
        TransactionCreatedEvent event = TransactionCreatedEvent.from(mapper.toDTO(transaction));
        OutboxEvent outboxEvent = new OutboxEvent();
        outboxEvent.setAggregateId(transaction.getId());
        outboxEvent.setTopic(KafkaConfig.TRANSACTION_CREATED_TOPIC);
        outboxEvent.setEventKey(transaction.getAccountId().toString());
        try {
            outboxEvent.setPayload(objectMapper.writeValueAsString(event));
        } catch (JsonProcessingException e) {
            throw new IllegalStateException("Sérialisation de l'événement impossible", e);
        }
        return outboxEvent;
    }
}
