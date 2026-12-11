package dev.swirlit.demo.user.service;

import dev.swirlit.demo.common.domain.OrderStatus;
import dev.swirlit.demo.common.event.EventIds;
import dev.swirlit.demo.common.event.OrderEvent;
import dev.swirlit.demo.common.util.Constants;
import dev.swirlit.demo.user.domain.User;
import dev.swirlit.demo.user.repository.UserRepository;

import org.apache.kafka.clients.producer.ProducerRecord;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.kafka.annotation.KafkaListener;
import org.springframework.kafka.core.KafkaTemplate;
import org.springframework.messaging.handler.annotation.Header;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

@Service
public class OrderListener {

    private static final Logger log = LoggerFactory.getLogger(OrderListener.class);

    private final UserRepository userRepository;
    private final NotificationService notificationService;
    private final KafkaTemplate<Object, Object> kafkaTemplate;
    private final String resultTopic;

    public OrderListener(
            UserRepository userRepository,
            NotificationService notificationService,
            KafkaTemplate<Object, Object> kafkaTemplate,
            @Value("${app.messaging.topics.result:" + Constants.ORDER_RESULT_TOPIC + "}") String resultTopic) {
        this.userRepository = userRepository;
        this.notificationService = notificationService;
        this.kafkaTemplate = kafkaTemplate;
        this.resultTopic = resultTopic;
    }

    @Transactional(readOnly = true)
    @KafkaListener(topics = "${app.messaging.topics.order:" + Constants.ORDER_TOPIC + "}", groupId = "${spring.kafka.consumer.group-id}")
    public void consume(OrderEvent event, @Header(name = EventIds.HEADER, required = false) byte[] eventId) {
        validateRequest(event);
        // Query the database directly rather than the Redis cache so a stale or forged cache entry cannot approve an order.
        User user = userRepository.findById(event.userId()).orElse(null);
        OrderEvent result;
        if (user != null) {
            notificationService.notifyUser(user, event);
            result = event.withResult(user.getName(), OrderStatus.APPROVED);
        } else {
            log.warn("Rejecting order {} because user {} does not exist", event.orderId(), event.userId());
            result = event.withResult(null, OrderStatus.REJECTED);
        }
        ProducerRecord<Object, Object> record = new ProducerRecord<>(resultTopic, event.orderId().toString(), result);
        String requestId = EventIds.read(eventId);
        EventIds.write(record.headers(), requestId == null ? null : EventIds.resultOf(requestId));
        kafkaTemplate.send(record).join();
    }

    private static void validateRequest(OrderEvent event) {
        if (event == null || event.orderId() == null || event.userId() == null || event.productId() == null) {
            throw new IllegalArgumentException("Order request identifiers are required");
        }
        event.requireReadableSchema();
    }
}
