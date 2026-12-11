package dev.swirlit.demo.order.config;

import java.sql.Connection;
import java.sql.SQLException;
import javax.sql.DataSource;

import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;
import org.mockito.InjectMocks;
import org.mockito.Mock;
import org.mockito.junit.jupiter.MockitoExtension;
import org.springframework.boot.health.contributor.Health;
import org.springframework.boot.health.contributor.Status;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.mockito.Mockito.when;

@ExtendWith(MockitoExtension.class)
class DatabaseHealthIndicatorTest {

    @Mock
    private DataSource dataSource;
    @Mock
    private Connection connection;

    @InjectMocks
    private DatabaseHealthIndicator databaseHealthIndicator;

    @Test
    void health_shouldReturnUp_whenConnectionIsValid() throws Exception {
        when(dataSource.getConnection()).thenReturn(connection);
        when(connection.isValid(2)).thenReturn(true);

        Health health = databaseHealthIndicator.health();

        assertEquals(Status.UP, health.getStatus());
        assertFalse(health.getDetails().containsKey("orderCount"));
    }

    @Test
    void health_shouldReturnDown_whenConnectionIsInvalid() throws Exception {
        when(dataSource.getConnection()).thenReturn(connection);
        when(connection.isValid(2)).thenReturn(false);

        Health health = databaseHealthIndicator.health();

        assertEquals(Status.DOWN, health.getStatus());
    }

    @Test
    void health_shouldReturnDownWithClassNameOnly_whenDataSourceThrows() throws Exception {
        when(dataSource.getConnection()).thenThrow(new SQLException("sensitive internal host details"));

        Health health = databaseHealthIndicator.health();

        assertEquals(Status.DOWN, health.getStatus());
        assertEquals("SQLException", health.getDetails().get("error"));
    }
}
