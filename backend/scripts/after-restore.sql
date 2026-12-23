-- À exécuter UNE fois, avec le rôle propriétaire, juste après avoir restauré une sauvegarde et avant
-- de rouvrir l'API : psql "$DIRECT_URL" -v ON_ERROR_STOP=1 -f scripts/after-restore.sql
UPDATE system_state SET data_epoch = gen_random_uuid(), restored_at = now() WHERE id = 1
RETURNING data_epoch, restored_at;
