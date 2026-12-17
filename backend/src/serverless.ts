import 'reflect-metadata';
import { NestFactory } from '@nestjs/core';
import { ExpressAdapter } from '@nestjs/platform-express';
import type { IncomingMessage, ServerResponse } from 'node:http';
import express, { Express } from 'express';
import { AppModule } from './app.module';
import { configureApp, logLevelsFor } from './bootstrap';
import { parseEnv } from './config/env';

let cachedServer: Promise<Express> | undefined;

/**
 * Initialise l'application Nest une seule fois par instance de fonction
 * (réutilisée tant que l'instance reste chaude). Aucun état métier n'est conservé.
 */
function getServer(): Promise<Express> {
  if (!cachedServer) {
    cachedServer = (async () => {
      const env = parseEnv();
      const server = express();
      const app = await NestFactory.create(AppModule.register(env), new ExpressAdapter(server), {
        logger: logLevelsFor(env.LOG_LEVEL),
      });
      configureApp(app, env);
      await app.init();
      return server;
    })().catch((error: unknown) => {
      // Ne pas mettre en cache un démarrage raté : la requête suivante réessaiera.
      cachedServer = undefined;
      throw error;
    });
  }
  return cachedServer;
}

const STARTUP_FAILURE_BODY = JSON.stringify({
  error: { code: 'internal_error', message: 'Erreur interne du serveur', statusCode: 500 },
});

/**
 * Point d'entrée Vercel. Utilise uniquement l'API Node native (`IncomingMessage` /
 * `ServerResponse`) : les helpers Express ne sont disponibles qu'une fois l'app démarrée.
 */
export async function handler(req: IncomingMessage, res: ServerResponse): Promise<void> {
  try {
    const server = await getServer();
    server(req as never, res as never);
  } catch {
    // Aucun détail (ni message d'erreur, ni valeur de configuration) n'est renvoyé au client.
    res.statusCode = 500;
    res.setHeader('Content-Type', 'application/json; charset=utf-8');
    res.end(STARTUP_FAILURE_BODY);
  }
}

export default handler;
