import 'reflect-metadata';
import { NestFactory } from '@nestjs/core';
import { Logger } from '@nestjs/common';
import { AppModule } from './app.module';
import { configureApp, logLevelsFor } from './bootstrap';
import { parseEnv } from './config/env';

async function main(): Promise<void> {
  const env = parseEnv();
  const app = await NestFactory.create(AppModule.register(env), {
    logger: logLevelsFor(env.LOG_LEVEL),
  });
  configureApp(app, env);
  app.enableShutdownHooks();
  const port = Number(process.env.PORT ?? 3000);
  await app.listen(port);
  new Logger('Bootstrap').log(`API TopPos démarrée sur le port ${port}`);
}

void main();
