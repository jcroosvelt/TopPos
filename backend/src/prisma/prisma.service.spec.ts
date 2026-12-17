import { parseEnv } from '../config/env';
import { PrismaService } from './prisma.service';

describe('PrismaService.withTenant', () => {
  const service = new PrismaService(
    parseEnv({ DATABASE_URL: 'postgresql://u:p@localhost:5432/db', JWT_SECRET: 'x'.repeat(32) }),
  );

  it.each(['', 'not-a-uuid', "11111111-1111-1111-1111-111111111111'; DROP TABLE tenants;--"])(
    'refuse un tenantId qui n’est pas un UUID (%j) avant toute requête',
    async (bad) => {
      const work = jest.fn();
      await expect(service.withTenant(bad, work)).rejects.toThrow(/UUID/);
      expect(work).not.toHaveBeenCalled();
    },
  );
});
