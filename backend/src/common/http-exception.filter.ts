import {
  ArgumentsHost,
  Catch,
  ExceptionFilter,
  HttpException,
  HttpStatus,
  Logger,
} from '@nestjs/common';
import type { Request, Response } from 'express';

export interface ErrorBody {
  error: {
    code: string;
    message: string;
    statusCode: number;
    requestId?: string;
    details?: unknown;
    [extra: string]: unknown;
  };
}

const STATUS_CODES: Record<number, string> = {
  400: 'bad_request',
  401: 'unauthorized',
  403: 'forbidden',
  404: 'not_found',
  409: 'conflict',
  422: 'unprocessable_entity',
  429: 'too_many_requests',
  503: 'service_unavailable',
};

/**
 * Format d'erreur unique pour toute l'API. Les erreurs inattendues ne révèlent
 * ni message interne ni trace : elles sont journalisées côté serveur uniquement.
 */
@Catch()
export class AllExceptionsFilter implements ExceptionFilter {
  private readonly logger = new Logger(AllExceptionsFilter.name);

  catch(exception: unknown, host: ArgumentsHost): void {
    const http = host.switchToHttp();
    const request = http.getRequest<Request>();
    const response = http.getResponse<Response>();

    let statusCode = HttpStatus.INTERNAL_SERVER_ERROR;
    let message = 'Erreur interne du serveur';
    let details: unknown;
    let customCode: string | undefined;
    const extras: Record<string, string | number | boolean> = {};

    if (exception instanceof HttpException) {
      statusCode = exception.getStatus();
      const payload = exception.getResponse();
      if (typeof payload === 'string') {
        message = payload;
      } else if (typeof payload === 'object' && payload !== null) {
        const record = payload as Record<string, unknown>;
        if (typeof record.code === 'string') customCode = record.code;
        // Champs scalaires utiles au client (ex. état de licence, limite atteinte) : conservés.
        for (const [key, value] of Object.entries(record)) {
          if (['code', 'message', 'error', 'statusCode'].includes(key)) continue;
          if (['string', 'number', 'boolean'].includes(typeof value)) {
            extras[key] = value as string | number | boolean;
          }
        }
        if (typeof record.message === 'string') {
          message = record.message;
        } else if (Array.isArray(record.message)) {
          message = 'Requête invalide';
          details = record.message;
        }
      }
    } else {
      this.logger.error(
        `Erreur non gérée [${request.requestId ?? 'sans-id'}] ${request.method} ${request.path}`,
        exception instanceof Error ? exception.stack : String(exception),
      );
    }

    const body: ErrorBody = {
      error: {
        code:
          customCode ??
          STATUS_CODES[statusCode] ??
          (statusCode >= 500 ? 'internal_error' : 'error'),
        message,
        statusCode,
        requestId: request.requestId,
        ...extras,
        ...(details !== undefined ? { details } : {}),
      },
    };
    response.status(statusCode).json(body);
  }
}
