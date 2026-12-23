import { INestApplication, LogLevel, ValidationPipe } from '@nestjs/common';
import type { NestExpressApplication } from '@nestjs/platform-express';
import { DocumentBuilder, SwaggerModule } from '@nestjs/swagger';
import type { Express } from 'express';
import helmet from 'helmet';
import { AppEnv } from './config/env';
import { AllExceptionsFilter } from './common/http-exception.filter';
import { requestIdMiddleware } from './common/request-id.middleware';
import { textSafetyMiddleware } from './common/text-safety.middleware';
import { APP_VERSION } from './health/version';

export const API_PREFIX = 'api/v1';

const LOG_LEVELS: Record<AppEnv['LOG_LEVEL'], LogLevel[]> = {
  error: ['error'],
  warn: ['error', 'warn'],
  log: ['error', 'warn', 'log'],
  debug: ['error', 'warn', 'log', 'debug'],
  verbose: ['error', 'warn', 'log', 'debug', 'verbose'],
};

export function logLevelsFor(level: AppEnv['LOG_LEVEL']): LogLevel[] {
  return LOG_LEVELS[level];
}

/** Configuration commune au serveur local et à la fonction serverless Vercel. */
export function configureApp(app: INestApplication, env: AppEnv): void {
  app.setGlobalPrefix(API_PREFIX);
  (app.getHttpAdapter().getInstance() as Express).set('trust proxy', env.TRUST_PROXY_HOPS);
  app.use(requestIdMiddleware);
  // 50 ventes hors ligne de plusieurs dizaines de lignes dépassent les 100 ko par défaut d'Express.
  (app as NestExpressApplication).useBodyParser('json', { limit: '1mb' });
  app.use(textSafetyMiddleware);
  app.use(helmet());
  app.enableCors({
    origin: env.CORS_ORIGINS,
    methods: ['GET', 'POST', 'PUT', 'PATCH', 'DELETE'],
    allowedHeaders: ['Authorization', 'Content-Type', 'Idempotency-Key', 'X-Request-Id'],
    exposedHeaders: ['X-Request-Id'],
    maxAge: 600,
  });
  app.useGlobalPipes(
    new ValidationPipe({ whitelist: true, forbidNonWhitelisted: true, transform: true }),
  );
  app.useGlobalFilters(new AllExceptionsFilter());

  if (env.SWAGGER_ENABLED) {
    const document = SwaggerModule.createDocument(
      app,
      new DocumentBuilder()
        .setTitle('TopPos API')
        .setDescription('API REST de TopPos (point de vente et gestion commerciale).')
        .setVersion(APP_VERSION)
        .addBearerAuth()
        .build(),
    );
    SwaggerModule.setup(`${API_PREFIX}/docs`, app, document);
  }
}
