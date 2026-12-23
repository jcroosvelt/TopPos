ALTER TABLE "sync_operations" DROP CONSTRAINT "sync_operations_tenant_id_original_user_id_fkey";
ALTER TABLE "sync_operations" DROP COLUMN "original_user_id";
DROP TABLE "system_state";
