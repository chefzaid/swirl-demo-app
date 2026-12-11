import { afterEach, beforeEach, describe, expect, it } from "vitest";
import { TestBed } from '@angular/core/testing';
import { provideHttpClient } from '@angular/common/http';
import { HttpTestingController, provideHttpClientTesting } from '@angular/common/http/testing';
import { OrderService } from './order.service';
import { Order, CreateOrderRequest } from '../models/order.model';

describe('OrderService', () => {
    let service: OrderService;
    let http: HttpTestingController;

    beforeEach(() => {
        TestBed.configureTestingModule({
            providers: [provideHttpClient(), provideHttpClientTesting()]
        });
        service = TestBed.inject(OrderService);
        http = TestBed.inject(HttpTestingController);
    });

    afterEach(() => {
        http.verify();
    });

    it('should fetch orders', () => {
        const mockOrders: Order[] = [{ id: 1, userId: 1, userName: 'User', productId: 2, status: 'PENDING' }];

        service.getAllOrders().subscribe(data => {
            expect(data).toEqual(mockOrders);
        });

        const req = http.expectOne('/api/orders');
        expect(req.request.method).toBe('GET');
        req.flush(mockOrders);
    });

    it('should create order', () => {
        const order: Order = { id: 1, userId: 1, userName: 'User', productId: 2, status: 'PENDING' };

        service.createOrder(order).subscribe(data => {
            expect(data).toEqual(order);
        });

        const req = http.expectOne('/api/orders');
        expect(req.request.method).toBe('POST');
        req.flush(order);
    });

    it('should fetch order by id', () => {
        const order: Order = { id: 3, userId: 1, userName: 'User', productId: 2, status: 'APPROVED' };

        service.getOrderById(3).subscribe(data => {
            expect(data).toEqual(order);
        });

        const req = http.expectOne('/api/orders/3');
        expect(req.request.method).toBe('GET');
        req.flush(order);
    });

    it('should update order', () => {
        const update: CreateOrderRequest = { userId: 2, productId: 20 };
        const order: Order = { id: 3, userId: 2, userName: null, productId: 20, status: 'PENDING' };

        service.updateOrder(3, update).subscribe(data => expect(data).toEqual(order));

        const req = http.expectOne('/api/orders/3');
        expect(req.request.method).toBe('PUT');
        expect(req.request.body).toEqual(update);
        req.flush(order);
    });

    it('should delete order', () => {
        service.deleteOrder(3).subscribe();

        const req = http.expectOne('/api/orders/3');
        expect(req.request.method).toBe('DELETE');
        req.flush(null);
    });

    it('should return server message when available', () => {
        let receivedError: unknown;
        service.getAllOrders().subscribe({
            next: () => { throw new Error('expected error'); },
            error: (error) => {
                receivedError = error;
            }
        });

        const req = http.expectOne('/api/orders');
        req.flush({ message: 'order failure' }, { status: 500, statusText: 'Server Error' });
        expect(receivedError).toBe('order failure');
    });

    it('should return a fallback title when problem details omit a message', () => {
        let receivedError: unknown;
        service.getAllOrders().subscribe({
            next: () => { throw new Error('expected error'); },
            error: (error) => {
                receivedError = error;
            }
        });

        const req = http.expectOne('/api/orders');
        req.flush({}, { status: 500, statusText: 'Server Error' });
        expect(receivedError).toBe('Request failed (500)');
    });

    it('should return client-side error message', () => {
        let receivedError: unknown;
        service.getAllOrders().subscribe({
            next: () => { throw new Error('expected error'); },
            error: (error) => {
                receivedError = error;
            }
        });

        const req = http.expectOne('/api/orders');
        req.error(new ErrorEvent('NetworkError', { message: 'client order issue' }));
        expect(receivedError).toContain('client order issue');
    });
});
