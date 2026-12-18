import { ApiHarness, Tenant, uniq } from './api-harness';

describe('API Phase 5 — clients, crédit, achats, dépenses, trésorerie (PostgreSQL réel, RLS active)', () => {
  const h = new ApiHarness();
  let acme: Tenant;
  let globex: Tenant;
  let owner: string;
  let gOwner: string;
  let branchId: string;
  let unitPce: string;
  let cashMethod: string;
  let cardMethod: string;
  let sessionId: string;

  const key = () => `k-${uniq()}-abcdef`;

  async function product(price: string, cost: string, stock: string | null) {
    const res = await h
      .post(owner, '/products', {
        name: `Article ${uniq()}`,
        unitId: unitPce,
        variants: [{ salePrice: price, costPrice: cost }],
      })
      .expect(201);
    const v = res.body.variants[0].id as string;
    if (stock) {
      await h
        .post(owner, '/stock/movements', {
          branchId,
          variantId: v,
          type: 'initial',
          quantity: stock,
        })
        .expect(201);
    }
    return v;
  }
  const stockOf = async (variantId: string) =>
    (await h.get(owner, `/stock/balances?branchId=${branchId}&variantId=${variantId}`).expect(200))
      .body.items[0]?.quantity;

  async function customer(limit: string, name = `Client ${uniq()}`) {
    const r = await h.post(owner, '/customers', { name, creditLimit: limit }).expect(201);
    return r.body.id as string;
  }
  const balanceOf = async (id: string) =>
    (await h.get(owner, `/customers/${id}`).expect(200)).body.balance as string;

  const sell = (token: string, body: object, k = key()) =>
    h.post(token, '/sales', body).set('Idempotency-Key', k);

  async function account(name = `Compte ${uniq()}`, opening = '0') {
    return (
      await h
        .post(owner, '/finance/accounts', { name, kind: 'bank', openingBalance: opening })
        .expect(201)
    ).body as { id: string; balance: string };
  }
  const accBalance = async (id: string) =>
    (
      (await h.get(owner, '/finance/accounts').expect(200)).body as Array<{
        id: string;
        balance: string;
      }>
    ).find((a) => a.id === id)!.balance;

  beforeAll(async () => {
    await h.start();
    acme = await h.provision('acme');
    globex = await h.provision('globex');
    owner = await h.activate(acme);
    gOwner = await h.activate(globex);
    branchId = (await h.get(owner, '/branches').expect(200)).body[0].id;
    unitPce = (await h.get(owner, '/units').expect(200)).body.find(
      (u: { code: string }) => u.code === 'pce',
    ).id;
    const methods = (await h.get(owner, '/payment-methods').expect(200)).body as Array<{
      id: string;
      code: string;
    }>;
    cashMethod = methods.find((m) => m.code === 'cash')!.id;
    cardMethod = methods.find((m) => m.code === 'card')!.id;
    sessionId = (
      await h.post(owner, '/cash-sessions', { branchId, openingFloat: '100.00' }).expect(201)
    ).body.id;
  });

  afterAll(async () => {
    await h.stop();
  });

  describe('permissions', () => {
    it('les rôles système reçoivent customers.view ; sales.credit est réservé aux responsables', async () => {
      const rows = await h.sql<{ role: string; code: string }>(
        `SELECT r.code AS role, p.code FROM role_permissions rp
         JOIN roles r ON r.id = rp.role_id AND r.tenant_id = rp.tenant_id
         JOIN permissions p ON p.id = rp.permission_id
         WHERE rp.tenant_id = $1 AND p.code IN ('customers.view', 'sales.credit')`,
        [acme.tenantId],
      );
      const has = (role: string, code: string) =>
        rows.some((r) => r.role === role && r.code === code);
      expect(has('owner', 'sales.credit')).toBe(true);
      expect(has('manager', 'sales.credit')).toBe(true);
      expect(has('cashier', 'customers.view')).toBe(true);
      expect(has('cashier', 'sales.credit')).toBe(false);
      expect(has('accountant', 'customers.view')).toBe(true);
    });

    it('chaque route exige sa permission', async () => {
      const nobody = await h.userWith(owner, acme, ['sales.view']);
      await h.get(nobody.token, '/customers').expect(403);
      await h.post(nobody.token, '/customers', { name: 'X' }).expect(403);
      await h.get(nobody.token, '/finance/summary').expect(403);
      await h.get(nobody.token, '/purchases').expect(403);
      await h.get(nobody.token, '/expenses').expect(403);
      const viewer = await h.userWith(owner, acme, ['customers.view']);
      await h.get(viewer.token, '/customers').expect(200);
      await h.post(viewer.token, '/customers', { name: 'X' }).expect(403);
    });
  });

  describe('clients', () => {
    it('création, version optimiste, désactivation, recherche', async () => {
      const name = `Marie ${uniq()}`;
      const c = await h
        .post(owner, '/customers', { name, phone: '509-0000', creditLimit: '500.00' })
        .expect(201);
      expect(c.body.balance).toBe('0.0000');
      expect(c.body.creditLimit).toBe('500.0000');
      expect(c.body.availableCredit).toBe('500.0000');
      await h
        .patch(owner, `/customers/${c.body.id}`, { version: 1, creditLimit: '800.00' })
        .expect(200);
      const stale = await h
        .patch(owner, `/customers/${c.body.id}`, { version: 1, name: 'Autre' })
        .expect(409);
      expect(stale.body.error.code).toBe('version_conflict');
      const found = await h.get(owner, `/customers?q=${name.slice(0, 8)}`).expect(200);
      expect(found.body.items.map((x: { id: string }) => x.id)).toContain(c.body.id);
      await h.post(owner, '/customers', { name: 'Neg', creditLimit: '-5' }).expect(400);
    });

    it('un client est invisible pour un autre tenant', async () => {
      const id = await customer('100.00');
      await h.get(gOwner, `/customers/${id}`).expect(404);
      const list = await h.get(gOwner, '/customers').expect(200);
      expect(list.body.items.map((x: { id: string }) => x.id)).not.toContain(id);
      await h
        .post(gOwner, `/customers/${id}/payments`, { amount: '1', methodId: cashMethod })
        .set('Idempotency-Key', key())
        .expect(404);
    });
  });

  describe('vente à crédit', () => {
    it('crée la créance, borne la limite et exige le droit sales.credit', async () => {
      const v = await product('30.00', '10.00', '100');
      const c = await customer('100.00');
      const line = [{ variantId: v, quantity: '2' }]; // total 60

      // Sans l'option onCredit : refus classique.
      const short = await sell(owner, {
        lines: line,
        payments: [{ methodId: cashMethod, amount: '20.00' }],
        customerId: c,
      }).expect(422);
      expect(short.body.error.code).toBe('payment_insufficient');

      // Sans client : refus.
      const noCustomer = await sell(owner, {
        lines: line,
        payments: [{ methodId: cashMethod, amount: '20.00' }],
        onCredit: true,
      }).expect(422);
      expect(noCustomer.body.error.code).toBe('customer_required');

      // Sans le droit : 403.
      const cashier = await h.userWith(owner, acme, [
        'sales.view',
        'sales.create',
        'customers.view',
        'cash.manage',
      ]);
      await h.post(cashier.token, '/cash-sessions', { branchId, openingFloat: '0' }).expect(201);
      await sell(cashier.token, {
        lines: line,
        payments: [{ methodId: cashMethod, amount: '20.00' }],
        customerId: c,
        onCredit: true,
      }).expect(403);

      // Vente à crédit valide : 20 payés, 40 en créance.
      const ok = await sell(owner, {
        lines: line,
        payments: [{ methodId: cashMethod, amount: '20.00' }],
        customerId: c,
        onCredit: true,
      }).expect(201);
      expect(ok.body.total).toBe('60.0000');
      expect(ok.body.tendered).toBe('20.0000');
      expect(ok.body.creditAmount).toBe('40.0000');
      expect(ok.body.changeGiven).toBe('0.0000');
      expect(ok.body.customer.id).toBe(c);
      expect(await balanceOf(c)).toBe('40.0000');
      expect(await stockOf(v)).toBe('98.000');

      // Caisse : seuls les 20 encaissés entrent en caisse.
      const cashRows = await h.sql<{ amount: string }>(
        `SELECT amount FROM cash_movements WHERE sale_id = $1 AND type = 'sale'`,
        [ok.body.id],
      );
      expect(Number(cashRows[0].amount)).toBe(20);

      // Dépassement : 40 + 70 > 100.
      const over = await sell(owner, {
        lines: [{ variantId: v, quantity: '3' }],
        payments: [],
        customerId: c,
        onCredit: true,
      }).expect(422);
      expect(over.body.error.code).toBe('credit_limit_exceeded');
      expect(await balanceOf(c)).toBe('40.0000');
    });

    it('un client sans limite ne peut pas acheter à crédit ; vente 100 % crédit sans paiement', async () => {
      const v = await product('10.00', '4.00', '50');
      const noLimit = await customer('0');
      const denied = await sell(owner, {
        lines: [{ variantId: v, quantity: '1' }],
        payments: [],
        customerId: noLimit,
        onCredit: true,
      }).expect(422);
      expect(denied.body.error.code).toBe('credit_not_allowed');

      const c = await customer('100.00');
      const full = await sell(owner, {
        lines: [{ variantId: v, quantity: '3' }],
        payments: [],
        customerId: c,
        onCredit: true,
      }).expect(201);
      expect(full.body.creditAmount).toBe('30.0000');
      expect(full.body.payments).toHaveLength(0);
      expect(await balanceOf(c)).toBe('30.0000');
      // Aucune écriture de caisse pour une vente entièrement à crédit.
      const cash = await h.sql(`SELECT 1 FROM cash_movements WHERE sale_id = $1`, [full.body.id]);
      expect(cash).toHaveLength(0);
    });

    it('rejeu idempotent : une seule créance', async () => {
      const v = await product('10.00', '4.00', '50');
      const c = await customer('100.00');
      const k = key();
      const body = {
        lines: [{ variantId: v, quantity: '2' }],
        payments: [],
        customerId: c,
        onCredit: true,
      };
      const a = await sell(owner, body, k).expect(201);
      const b = await sell(owner, body, k).expect(200);
      expect(b.body.id).toBe(a.body.id);
      expect(b.body.replayed).toBe(true);
      expect(await balanceOf(c)).toBe('20.0000');
    });

    it('concurrence : la limite tient face à des ventes simultanées', async () => {
      const v = await product('30.00', '10.00', '100');
      const c = await customer('100.00');
      const results = await Promise.all(
        Array.from({ length: 6 }, () =>
          sell(owner, {
            lines: [{ variantId: v, quantity: '1' }],
            payments: [],
            customerId: c,
            onCredit: true,
          }),
        ),
      );
      const ok = results.filter((r) => r.status === 201);
      expect(ok).toHaveLength(3); // 3 × 30 = 90 ≤ 100 ; la 4e dépasserait
      expect(results.filter((r) => r.status === 422)).toHaveLength(3);
      expect(await balanceOf(c)).toBe('90.0000');
      expect(await stockOf(v)).toBe('97.000');
    });

    it('annulation : la créance est contre-passée', async () => {
      const v = await product('10.00', '4.00', '50');
      const c = await customer('100.00');
      const s = await sell(owner, {
        lines: [{ variantId: v, quantity: '4' }],
        payments: [{ methodId: cashMethod, amount: '10.00' }],
        customerId: c,
        onCredit: true,
      }).expect(201);
      expect(await balanceOf(c)).toBe('30.0000');
      await h.post(owner, `/sales/${s.body.id}/void`, { reason: 'erreur de saisie' }).expect(201);
      expect(await balanceOf(c)).toBe('0.0000');
      expect(await stockOf(v)).toBe('50.000');
      const ledger = await h.get(owner, `/customers/${c}/ledger`).expect(200);
      expect(ledger.body.items.map((e: { type: string }) => e.type).sort()).toEqual([
        'sale_credit',
        'void_credit',
      ]);
    });

    it('retour sur vente à crédit : réduit d’abord la créance, puis rembourse le reste', async () => {
      const v = await product('10.00', '4.00', '50');
      const c = await customer('100.00');
      const s = await sell(owner, {
        lines: [{ variantId: v, quantity: '4' }], // total 40, payé 10, crédit 30
        payments: [{ methodId: cashMethod, amount: '10.00' }],
        customerId: c,
        onCredit: true,
      }).expect(201);
      const line = s.body.lines[0].id as string;
      const ret = (quantity: string, k = key()) =>
        h
          .post(owner, `/sales/${s.body.id}/returns`, {
            reason: 'retour client',
            refundMethodId: cashMethod,
            lines: [{ saleLineId: line, quantity }],
          })
          .set('Idempotency-Key', k);
      // 1 article (10) : entièrement absorbé par la créance, aucun remboursement d'espèces.
      const k1 = key();
      const r1 = await ret('1', k1).expect(201);
      expect(r1.body).toMatchObject({
        refundTotal: '10.0000',
        creditReduction: '10.0000',
        cashRefund: '0.0000',
      });
      expect(await balanceOf(c)).toBe('20.0000');
      // Rejeu : même résultat, aucun second effet.
      const again = await ret('1', k1).expect(200);
      expect(again.body).toMatchObject({
        id: r1.body.id,
        creditReduction: '10.0000',
        replayed: true,
      });
      expect(await balanceOf(c)).toBe('20.0000');
      // 3 articles (30) : 20 de créance restante, 10 remboursés en espèces.
      const cashBefore = (await h.get(owner, `/cash-sessions/${sessionId}`).expect(200)).body.cash
        .expected as string;
      const r2 = await ret('3').expect(201);
      expect(r2.body).toMatchObject({
        refundTotal: '30.0000',
        creditReduction: '20.0000',
        cashRefund: '10.0000',
      });
      expect(await balanceOf(c)).toBe('0.0000');
      const cashAfter = (await h.get(owner, `/cash-sessions/${sessionId}`).expect(200)).body.cash
        .expected as string;
      expect(Number(cashBefore) - Number(cashAfter)).toBe(10);
      expect(await stockOf(v)).toBe('50.000');
      // Une vente avec retours ne peut plus être annulée.
      const v2 = await h
        .post(owner, `/sales/${s.body.id}/void`, { reason: 'trop tard' })
        .expect(409);
      expect(v2.body.error.code).toBe('sale_has_returns');
      const ledger = await h.get(owner, `/customers/${c}/ledger`).expect(200);
      expect(ledger.body.items.map((e: { type: string }) => e.type).sort()).toEqual([
        'return_credit',
        'return_credit',
        'sale_credit',
      ]);
    });

    it('le journal client est en ajout seul', async () => {
      const v = await product('10.00', '4.00', '10');
      const c = await customer('100.00');
      await sell(owner, {
        lines: [{ variantId: v, quantity: '1' }],
        payments: [],
        customerId: c,
        onCredit: true,
      }).expect(201);
      await expect(
        h.sql(`UPDATE customer_ledger_entries SET amount = 1 WHERE customer_id = $1`, [c]),
      ).rejects.toThrow();
      await expect(
        h.sql(`DELETE FROM customer_ledger_entries WHERE customer_id = $1`, [c]),
      ).rejects.toThrow();
      await expect(
        h.sql(`UPDATE sales SET credit_amount = 0 WHERE customer_id = $1`, [c]),
      ).rejects.toThrow();
    });
  });

  describe('règlements clients', () => {
    it('espèces : entre en caisse ; bornes, idempotence, caisse requise', async () => {
      const v = await product('50.00', '20.00', '10');
      const c = await customer('200.00');
      await sell(owner, {
        lines: [{ variantId: v, quantity: '2' }],
        payments: [],
        customerId: c,
        onCredit: true,
      }).expect(201); // dû : 100

      const k = key();
      const p = await h
        .post(owner, `/customers/${c}/payments`, { amount: '30.00', methodId: cashMethod })
        .set('Idempotency-Key', k)
        .expect(201);
      expect(p.body.customer.balance).toBe('70.0000');
      const replay = await h
        .post(owner, `/customers/${c}/payments`, { amount: '30.00', methodId: cashMethod })
        .set('Idempotency-Key', k)
        .expect(201);
      expect(replay.body.replayed).toBe(true);
      expect(await balanceOf(c)).toBe('70.0000');
      const diff = await h
        .post(owner, `/customers/${c}/payments`, { amount: '31.00', methodId: cashMethod })
        .set('Idempotency-Key', k)
        .expect(422);
      expect(diff.body.error.code).toBe('idempotency_conflict');

      const deposits = await h.sql<{ amount: string }>(
        `SELECT amount FROM cash_movements WHERE session_id = $1 AND type = 'deposit' AND reason LIKE 'règlement client%'`,
        [sessionId],
      );
      expect(deposits.some((d) => Number(d.amount) === 30)).toBe(true);

      const over = await h
        .post(owner, `/customers/${c}/payments`, { amount: '70.01', methodId: cashMethod })
        .set('Idempotency-Key', key())
        .expect(422);
      expect(over.body.error.code).toBe('payment_exceeds_balance');
      await h
        .post(owner, `/customers/${c}/payments`, { amount: '70.00', methodId: cashMethod })
        .set('Idempotency-Key', key())
        .expect(201);
      expect(await balanceOf(c)).toBe('0.0000');
      const nothing = await h
        .post(owner, `/customers/${c}/payments`, { amount: '1.00', methodId: cashMethod })
        .set('Idempotency-Key', key())
        .expect(409);
      expect(nothing.body.error.code).toBe('nothing_due');
      await h
        .post(owner, `/customers/${c}/payments`, { amount: '1.00', methodId: cashMethod })
        .expect(422);
    });

    it('espèces sans caisse ouverte : refus ; moyen non espèces : compte crédité', async () => {
      const v = await product('50.00', '20.00', '10');
      const c = await customer('200.00');
      await sell(owner, {
        lines: [{ variantId: v, quantity: '2' }],
        payments: [],
        customerId: c,
        onCredit: true,
      }).expect(201);
      const idle = await h.userWith(owner, acme, ['customers.view', 'cash.manage']);
      const noSession = await h
        .post(idle.token, `/customers/${c}/payments`, { amount: '10.00', methodId: cashMethod })
        .set('Idempotency-Key', key())
        .expect(409);
      expect(noSession.body.error.code).toBe('no_open_session');
      expect(await balanceOf(c)).toBe('100.0000'); // rien n'a été inscrit

      const noAccount = await h
        .post(owner, `/customers/${c}/payments`, { amount: '10.00', methodId: cardMethod })
        .set('Idempotency-Key', key())
        .expect(422);
      expect(noAccount.body.error.code).toBe('account_required');
      const acc = await account(undefined, '1000.00');
      await h
        .post(owner, `/customers/${c}/payments`, {
          amount: '25.00',
          methodId: cardMethod,
          accountId: acc.id,
        })
        .set('Idempotency-Key', key())
        .expect(201);
      expect(await accBalance(acc.id)).toBe('1025.0000');
      expect(await balanceOf(c)).toBe('75.0000');
    });
  });

  describe('comptes de trésorerie et dépenses', () => {
    it('solde = ouverture + mouvements ; nom unique', async () => {
      const name = `Banque ${uniq()}`;
      const a = await account(name, '500.00');
      expect(a.balance).toBe('500.0000');
      await h.post(owner, '/finance/accounts', { name, kind: 'bank' }).expect(409);
      await h
        .patch(owner, `/finance/accounts/${a.id}`, { version: 1, name: `${name}!` })
        .expect(200);
      await h.patch(owner, `/finance/accounts/${a.id}`, { version: 1, name: 'x' }).expect(409);
      await h.get(gOwner, '/finance/accounts').expect(200);
      const other = (await h.get(gOwner, '/finance/accounts').expect(200)).body as Array<{
        id: string;
      }>;
      expect(other.map((x) => x.id)).not.toContain(a.id);
    });

    it('dépense : débite le compte, annulation une seule fois, ligne immuable', async () => {
      const acc = await account(undefined, '300.00');
      const cat = (
        await h.post(owner, '/expense-categories', { name: `Loyer ${uniq()}` }).expect(201)
      ).body;
      const k = key();
      const body = {
        categoryId: cat.id,
        accountId: acc.id,
        amount: '120.00',
        description: 'Loyer',
      };
      const e = await h.post(owner, '/expenses', body).set('Idempotency-Key', k).expect(201);
      expect(e.body.status).toBe('recorded');
      expect(await accBalance(acc.id)).toBe('180.0000');
      const replay = await h.post(owner, '/expenses', body).set('Idempotency-Key', k).expect(201);
      expect(replay.body.id).toBe(e.body.id);
      expect(await accBalance(acc.id)).toBe('180.0000');
      const conflict = await h
        .post(owner, '/expenses', { ...body, amount: '121.00' })
        .set('Idempotency-Key', k)
        .expect(422);
      expect(conflict.body.error.code).toBe('idempotency_conflict');

      await h.post(owner, `/expenses/${e.body.id}/void`, { reason: 'doublon' }).expect(201);
      expect(await accBalance(acc.id)).toBe('300.0000');
      const again = await h
        .post(owner, `/expenses/${e.body.id}/void`, { reason: 'doublon' })
        .expect(409);
      expect(again.body.error.code).toBe('expense_already_voided');
      expect(await accBalance(acc.id)).toBe('300.0000');

      await expect(
        h.sql(`UPDATE expenses SET amount = 1 WHERE id = $1`, [e.body.id]),
      ).rejects.toThrow();
      await expect(h.sql(`DELETE FROM expenses WHERE id = $1`, [e.body.id])).rejects.toThrow();
      await expect(
        h.sql(`UPDATE financial_transactions SET amount = 1 WHERE account_id = $1`, [acc.id]),
      ).rejects.toThrow();
      // Compte ou catégorie d'un autre tenant : introuvable.
      const gAcc = (
        await h.post(gOwner, '/finance/accounts', { name: `G ${uniq()}`, kind: 'cash' }).expect(201)
      ).body;
      await h
        .post(owner, '/expenses', { ...body, accountId: gAcc.id })
        .set('Idempotency-Key', key())
        .expect(404);
    });
  });

  describe('achats et dettes fournisseurs', () => {
    it('achat : stock, dette, paiement partiel puis solde ; bornes et idempotence', async () => {
      const supplier = (
        await h.post(owner, '/suppliers', { name: `Fournisseur ${uniq()}` }).expect(201)
      ).body;
      const v1 = await product('20.00', '5.00', '10');
      const v2 = await product('40.00', '9.00', null);
      const acc = await account(undefined, '1000.00');
      const k = key();
      const body = {
        supplierId: supplier.id,
        branchId,
        invoiceRef: 'F-001',
        items: [
          { variantId: v1, quantity: '10', unitCost: '6.00' },
          { variantId: v2, quantity: '5', unitCost: '12.50' },
        ],
        payments: [{ accountId: acc.id, amount: '50.00' }],
        updateCostPrice: true,
      };
      const p = await h.post(owner, '/purchases', body).set('Idempotency-Key', k).expect(201);
      expect(p.body.number).toMatch(/^A-.+-000001$/);
      expect(p.body.total).toBe('122.5000'); // 60 + 62,50
      expect(p.body.paid).toBe('50.0000');
      expect(p.body.due).toBe('72.5000');
      expect(await stockOf(v1)).toBe('20.000');
      expect(await accBalance(acc.id)).toBe('950.0000');
      const cost = await h.sql<{ cost_price: string }>(
        `SELECT cost_price FROM product_variants WHERE id = $1`,
        [v1],
      );
      expect(Number(cost[0].cost_price)).toBe(6);

      const replay = await h.post(owner, '/purchases', body).set('Idempotency-Key', k).expect(201);
      expect(replay.body.id).toBe(p.body.id);
      expect(replay.body.replayed).toBe(true);
      expect(await stockOf(v1)).toBe('20.000');
      const diff = await h
        .post(owner, '/purchases', { ...body, items: [body.items[0]] })
        .set('Idempotency-Key', k)
        .expect(422);
      expect(diff.body.error.code).toBe('idempotency_conflict');

      const bal = (await h.get(owner, '/supplier-balances').expect(200)).body as Array<{
        id: string;
        balance: string;
      }>;
      expect(bal.find((b) => b.id === supplier.id)!.balance).toBe('72.5000');

      const over = await h
        .post(owner, `/purchases/${p.body.id}/payments`, { accountId: acc.id, amount: '72.51' })
        .set('Idempotency-Key', key())
        .expect(422);
      expect(over.body.error.code).toBe('payment_exceeds_due');
      const kp = key();
      await h
        .post(owner, `/purchases/${p.body.id}/payments`, { accountId: acc.id, amount: '72.50' })
        .set('Idempotency-Key', kp)
        .expect(201);
      await h
        .post(owner, `/purchases/${p.body.id}/payments`, { accountId: acc.id, amount: '72.50' })
        .set('Idempotency-Key', kp)
        .expect(201); // rejeu : pas de double débit
      expect(await accBalance(acc.id)).toBe('877.5000');
      const done = await h.get(owner, `/purchases/${p.body.id}`).expect(200);
      expect(done.body.due).toBe('0.0000');
      const settled = await h
        .post(owner, `/purchases/${p.body.id}/payments`, { accountId: acc.id, amount: '1.00' })
        .set('Idempotency-Key', key())
        .expect(409);
      expect(settled.body.error.code).toBe('nothing_due');
      const ledger = await h.get(owner, `/suppliers/${supplier.id}/ledger`).expect(200);
      expect(ledger.body.balance).toBe('0.0000');
      expect(ledger.body.items).toHaveLength(3);

      // Paiement initial supérieur au total : refusé, rien n'est créé.
      const tooMuch = await h
        .post(owner, '/purchases', {
          ...body,
          payments: [{ accountId: acc.id, amount: '999.00' }],
        })
        .set('Idempotency-Key', key())
        .expect(422);
      expect(tooMuch.body.error.code).toBe('payment_exceeds_total');
      expect(await stockOf(v1)).toBe('20.000');

      await expect(
        h.sql(`UPDATE purchases SET total = 1 WHERE id = $1`, [p.body.id]),
      ).rejects.toThrow();
      await expect(
        h.sql(`DELETE FROM supplier_ledger_entries WHERE supplier_id = $1`, [supplier.id]),
      ).rejects.toThrow();
      await h.get(gOwner, `/purchases/${p.body.id}`).expect(404);
    });

    it('un achat sans paiement crée une dette ; fournisseur ou article inconnu refusé', async () => {
      const supplier = (
        await h.post(owner, '/suppliers', { name: `Fournisseur ${uniq()}` }).expect(201)
      ).body;
      const v = await product('20.00', '5.00', null);
      const p = await h
        .post(owner, '/purchases', {
          supplierId: supplier.id,
          branchId,
          items: [{ variantId: v, quantity: '3', unitCost: '4.00' }],
        })
        .set('Idempotency-Key', key())
        .expect(201);
      expect(p.body.due).toBe('12.0000');
      await h
        .post(owner, '/purchases', {
          supplierId: '00000000-0000-4000-8000-000000000000',
          branchId,
          items: [{ variantId: v, quantity: '1', unitCost: '1.00' }],
        })
        .set('Idempotency-Key', key())
        .expect(404);
      await h
        .post(owner, '/purchases', {
          supplierId: supplier.id,
          branchId,
          items: [
            { variantId: '00000000-0000-4000-8000-000000000000', quantity: '1', unitCost: '1' },
          ],
        })
        .set('Idempotency-Key', key())
        .expect(404);
      await h
        .post(owner, '/purchases', {
          supplierId: supplier.id,
          branchId,
          items: [{ variantId: v, quantity: '1', unitCost: '1' }],
        })
        .expect(422); // clé d'idempotence obligatoire
    });
  });

  describe('intégrité', () => {
    it('toutes les tables de la phase ont la RLS forcée et un tenant_id', async () => {
      const tables = [
        'customers',
        'customer_ledger_entries',
        'financial_accounts',
        'financial_transactions',
        'supplier_ledger_entries',
        'purchases',
        'purchase_items',
        'purchase_payments',
        'expense_categories',
        'expenses',
      ];
      const rows = await h.sql<{
        relname: string;
        relrowsecurity: boolean;
        relforcerowsecurity: boolean;
      }>(
        `SELECT relname, relrowsecurity, relforcerowsecurity FROM pg_class WHERE relname = ANY($1)`,
        [tables],
      );
      expect(rows).toHaveLength(tables.length);
      for (const r of rows) {
        expect([r.relname, r.relrowsecurity, r.relforcerowsecurity]).toEqual([
          r.relname,
          true,
          true,
        ]);
      }
      const cols = await h.sql<{ table_name: string }>(
        `SELECT table_name FROM information_schema.columns
         WHERE column_name = 'tenant_id' AND table_name = ANY($1)`,
        [tables],
      );
      expect(cols).toHaveLength(tables.length);
    });

    it('deux règlements fournisseur simultanés ne dépassent jamais la dette', async () => {
      const supplier = (
        await h.post(owner, '/suppliers', { name: `Fournisseur ${uniq()}` }).expect(201)
      ).body;
      const v = await product('20.00', '5.00', null);
      const acc = await account(undefined, '1000.00');
      const p = (
        await h
          .post(owner, '/purchases', {
            supplierId: supplier.id,
            branchId,
            items: [{ variantId: v, quantity: '10', unitCost: '10.00' }],
          })
          .set('Idempotency-Key', key())
          .expect(201)
      ).body;
      const res = await Promise.all(
        [1, 2, 3].map(() =>
          h
            .post(owner, `/purchases/${p.id}/payments`, { accountId: acc.id, amount: '60.00' })
            .set('Idempotency-Key', key()),
        ),
      );
      expect(res.filter((r) => r.status === 201)).toHaveLength(1);
      expect(res.filter((r) => r.status === 422)).toHaveLength(2);
      expect((await h.get(owner, `/purchases/${p.id}`).expect(200)).body.due).toBe('40.0000');
      expect(await accBalance(acc.id)).toBe('940.0000');
    });
  });

  describe('synthèse financière', () => {
    it('revenu, coût des ventes, marge, dépenses, créances et dettes', async () => {
      const t = await h.provision('initech');
      const tok = await h.activate(t);
      const br = (await h.get(tok, '/branches').expect(200)).body[0].id;
      const unit = (await h.get(tok, '/units').expect(200)).body.find(
        (u: { code: string }) => u.code === 'pce',
      ).id;
      const meth = (await h.get(tok, '/payment-methods').expect(200)).body.find(
        (m: { code: string }) => m.code === 'cash',
      ).id;
      await h.post(tok, '/cash-sessions', { branchId: br, openingFloat: '0' }).expect(201);
      const prod = await h
        .post(tok, '/products', {
          name: 'Café',
          unitId: unit,
          variants: [{ salePrice: '10.00', costPrice: '4.00' }],
        })
        .expect(201);
      const v = prod.body.variants[0].id;
      await h
        .post(tok, '/stock/movements', {
          branchId: br,
          variantId: v,
          type: 'initial',
          quantity: '20',
        })
        .expect(201);
      const cust = (
        await h.post(tok, '/customers', { name: 'Paul', creditLimit: '100' }).expect(201)
      ).body.id;
      // 3 vendus au comptant + 2 à crédit : revenu 50, coût 20.
      await h
        .post(tok, '/sales', {
          lines: [{ variantId: v, quantity: '3' }],
          payments: [{ methodId: meth, amount: '30.00' }],
        })
        .set('Idempotency-Key', key())
        .expect(201);
      await h
        .post(tok, '/sales', {
          lines: [{ variantId: v, quantity: '2' }],
          payments: [],
          customerId: cust,
          onCredit: true,
        })
        .set('Idempotency-Key', key())
        .expect(201);
      const acc = (
        await h
          .post(tok, '/finance/accounts', {
            name: 'Caisse générale',
            kind: 'cash',
            openingBalance: '100',
          })
          .expect(201)
      ).body;
      const cat = (await h.post(tok, '/expense-categories', { name: 'Transport' }).expect(201))
        .body;
      await h
        .post(tok, '/expenses', {
          categoryId: cat.id,
          accountId: acc.id,
          amount: '7.00',
          description: 'Livraison',
        })
        .set('Idempotency-Key', key())
        .expect(201);
      const sup = (await h.post(tok, '/suppliers', { name: 'Grossiste' }).expect(201)).body;
      await h
        .post(tok, '/purchases', {
          supplierId: sup.id,
          branchId: br,
          items: [{ variantId: v, quantity: '10', unitCost: '4.00' }],
        })
        .set('Idempotency-Key', key())
        .expect(201); // dette 40, stock 20 - 5 + 10 = 25

      const s = (await h.get(tok, '/finance/summary').expect(200)).body;
      expect(s.currency).toBe('HTG');
      expect(s.revenueExTax).toBe('50.0000');
      expect(s.costOfGoodsSold).toBe('20.0000');
      expect(s.grossMargin).toBe('30.0000');
      expect(s.expenses).toBe('7.0000');
      expect(s.estimatedResult).toBe('23.0000');
      expect(s.receivables).toBe('20.0000');
      expect(s.payables).toBe('40.0000');
      expect(s.stockValueAtCost).toBe('100.0000'); // 25 × 4
      expect(s.accountsTotal).toBe('93.0000'); // 100 - 7
      expect(s.notice).toMatch(/comptabilité réglementaire/);
      // Période sans activité.
      const empty = (await h.get(tok, '/finance/summary?from=2000-01-01&to=2000-01-31').expect(200))
        .body;
      expect(empty.revenueExTax).toBe('0.0000');
      expect(empty.estimatedResult).toBe('0.0000');
      // Un autre tenant ne voit rien de ces chiffres.
      const other = (await h.get(gOwner, '/finance/summary').expect(200)).body;
      expect(other.revenueExTax).toBe('0.0000');
      expect(other.receivables).toBe('0.0000');
    });
  });
});
