import { describe, expect, it } from 'vitest';
import { HttpErrorResponse } from '@angular/common/http';
import { apiErrorMessage } from './api-error';

describe('apiErrorMessage', () => {
  it('returns the client ErrorEvent message when present', () => {
    const error = new HttpErrorResponse({
      error: new ErrorEvent('NetworkError', { message: 'offline' }),
      status: 0,
    });
    expect(apiErrorMessage(error)).toBe('offline');
  });

  it('returns a non-empty plain string error body', () => {
    const error = new HttpErrorResponse({ error: 'Upstream timeout', status: 504 });
    expect(apiErrorMessage(error)).toBe('Upstream timeout');
  });

  it('prefers ProblemDetails detail, then message, then title, then status', () => {
    expect(apiErrorMessage(new HttpErrorResponse({
      error: { detail: 'Email already used', message: 'conflict', title: 'Conflict' },
      status: 409,
    }))).toBe('Email already used');

    expect(apiErrorMessage(new HttpErrorResponse({
      error: { message: 'Validation failed', title: 'Bad Request' },
      status: 400,
    }))).toBe('Validation failed');

    expect(apiErrorMessage(new HttpErrorResponse({
      error: { title: 'Forbidden' },
      status: 403,
    }))).toBe('Forbidden');

    expect(apiErrorMessage(new HttpErrorResponse({ error: {}, status: 500 }))).toBe('Request failed (500)');
  });

  it('falls back to HttpErrorResponse.message when body is null', () => {
    const error = new HttpErrorResponse({ error: null, status: 503, statusText: 'Service Unavailable' });
    expect(apiErrorMessage(error)).toContain('503');
  });
});
