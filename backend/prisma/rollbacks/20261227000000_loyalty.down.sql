-- Retour arrière : refuse s'il existe des points ou un programme (les écritures ne peuvent pas être perdues).
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM "loyalty_entries") OR EXISTS (SELECT 1 FROM "loyalty_programs") THEN
    RAISE EXCEPTION 'Retour arrière refusé : un programme de fidélité ou des points existent';
  END IF;
END $$;
DROP TABLE "loyalty_entries", "loyalty_programs";
