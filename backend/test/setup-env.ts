// Variables minimales pour les tests sans base de données réelle (aucune connexion n'est ouverte).
process.env.NODE_ENV = 'test';
process.env.DATABASE_URL = 'postgresql://test_user:test_password@localhost:5432/test_db';
process.env.LOG_LEVEL = 'error';
process.env.JWT_SECRET = 'test-only-secret-that-is-at-least-32-characters-long';
