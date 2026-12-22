-- Double authentification (TOTP, RFC 6238) des comptes de l'éditeur. Secret chiffré (AES-256-GCM) par l'application.
ALTER TABLE "platform_admins"
  ADD COLUMN "totp_secret_enc" VARCHAR(200),
  ADD COLUMN "totp_enabled" BOOLEAN NOT NULL DEFAULT false,
  ADD COLUMN "totp_last_step" BIGINT;
