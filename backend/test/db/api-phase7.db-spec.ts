import { ApiHarness, Tenant, uniq } from './api-harness';

describe('API complément — retours fournisseur, virements, transferts de stock, bons de commande (PostgreSQL réel, RLS active)', () => {
  const h = new ApiHarness();
  let acme: Tenant;
  let globex: Tenant;
  let owner: string;
  let gOwner: string;
  let branchId: string;
  let unitPce: string;

  const key = () => `k-${uniq()}-abcdef`;

  async function product(cost: string, stock: string | null, br = branchId) {
    const res = await h
      .post(owner, '/products', {
        name: `Article ${uniq()}`,
        unitId: unitPce,
        variants: [{ salePrice: '30.00', costPrice: cost }],
      })
      .expect(201);
    const v = res.body.variants[0].id as string;
    if (stock) {
      await h
        .post(owner, '/stock/movements', {
          branchId: br,
          variantId: v,
          type: 'initial',
          quantity: stock,
        })
        .expect(201);
    }
    return v;
  }
  const stockOf = async (variantId: string, br = branchId) =>
    (await h.get(owner, `/stock/balances?branchId=${br}&variantId=${variantId}`).expect(200)).body
      .items[0]?.quantity;
  const supplier = async () =>
    (await h.post(owner, '/suppliers', { name: `Fournisseur ${uniq()}` }).expect(201)).body
      .id as string;
  async function account(opening = '0') {
    return (
      await h
        .post(owner, '/finance/accounts', {
          name: `Compte ${uniq()}`,
          kind: 'bank',
          openingBalance: opening,
        })
        .expect(201)
    ).body as { id: string };
  }
  const accBalance = async (id: string) =>
    (
      (await h.get(owner, '/finance/accounts').expect(200)).body as Array<{
        id: string;
        balance: string;
      }>
    ).find((a) => a.id === id)!.balance;
  const supplierBalance = async (id: string) =>
    (
      (await h.get(owner, '/supplier-balances').expect(200)).body as Array<{
        id: string;
        balance: string;
      }>
    ).find((b) => b.id === id)!.balance;

  async function purchase(
    supplierId: string,
    v: string,
    qty: string,
    cost: string,
    paid?: { accountId: string; amount: string },
  ) {
    return (
      await h
        .post(owner, '/purchases', {
          supplierId,
          branchId,
          items: [{ variantId: v, quantity: qty, unitCost: cost }],
          payments: paid ? [paid] : undefined,
        })
        .set('Idempotency-Key', key())
        .expect(201)
    ).body;
  }

  beforeAll(async () => {
    await h.start();
    acme = await h.provision('acme7');
    globex = await h.provision('globex7');
    owner = await h.activate(acme);
    gOwner = await h.activate(globex);
    branchId = (await h.get(owner, '/branches').expect(200)).body[0].id;
    unitPce = (await h.get(owner, '/units').expect(200)).body.find(
      (u: { code: string }) => u.code === 'pce',
    ).id;
  });

  afterAll(async () => {
    await h.stop();
  });

  describe('retours fournisseur et annulation d’achat', () => {
    it('annulation d’un achat partiellement payé : dette effacée, reste remboursé, stock sorti, rejeu sans effet', async () => {
      const s = await supplier();
      const v = await product('5.00', null);
      const acc = await account('1000.00');
      const p = await purchase(s, v, '10', '10.00', { accountId: acc.id, amount: '30.00' });
      expect(p.due).toBe('70.0000');
      expect(await stockOf(v)).toBe('10.000');
      expect(await accBalance(acc.id)).toBe('970.0000');

      const k = key();
      const body = { reason: 'Mauvaise livraison', refundAccountId: acc.id };
      const res = await h
        .post(owner, `/purchases/${p.id}/void`, body)
        .set('Idempotency-Key', k)
        .expect(201);
      expect(res.body.status).toBe('voided');
      expect(res.body.due).toBe('0.0000');
      expect(res.body.paid).toBe('0.0000');
      expect(res.body.returns[0]).toMatchObject({
        isVoid: true,
        total: '100.0000',
        debtReduction: '70.0000',
        refundAmount: '30.0000',
      });
      expect(await stockOf(v)).toBe('0.000');
      expect(await accBalance(acc.id)).toBe('1000.0000');
      expect(await supplierBalance(s)).toBe('0.0000');

      const replay = await h
        .post(owner, `/purchases/${p.id}/void`, body)
        .set('Idempotency-Key', k)
        .expect(201);
      expect(replay.body.replayed).toBe(true);
      expect(await accBalance(acc.id)).toBe('1000.0000');

      const again = await h
        .post(owner, `/purchases/${p.id}/void`, body)
        .set('Idempotency-Key', key())
        .expect(409);
      expect(again.body.error.code).toBe('purchase_voided');
      const pay = await h
        .post(owner, `/purchases/${p.id}/payments`, { accountId: acc.id, amount: '1.00' })
        .set('Idempotency-Key', key());
      expect(pay.status).toBe(409);
    });

    it('retour partiel : réduit la dette sans rien rembourser ; quantités bornées', async () => {
      const s = await supplier();
      const v = await product('5.00', null);
      const p = await purchase(s, v, '10', '10.00');
      expect(await supplierBalance(s)).toBe('100.0000');
      const r = await h
        .post(owner, `/purchases/${p.id}/returns`, {
          reason: 'Défaut',
          items: [{ variantId: v, quantity: '4' }],
        })
        .set('Idempotency-Key', key())
        .expect(201);
      expect(r.body.status).toBe('returned');
      expect(r.body.returned).toBe('40.0000');
      expect(r.body.due).toBe('60.0000');
      expect(await supplierBalance(s)).toBe('60.0000');
      expect(await stockOf(v)).toBe('6.000');

      const over = await h
        .post(owner, `/purchases/${p.id}/returns`, {
          reason: 'x',
          items: [{ variantId: v, quantity: '6.001' }],
        })
        .set('Idempotency-Key', key())
        .expect(422);
      expect(over.body.error.code).toBe('return_exceeds_purchased');
      const unknown = await h
        .post(owner, `/purchases/${p.id}/returns`, {
          reason: 'x',
          items: [{ variantId: await product('1.00', null), quantity: '1' }],
        })
        .set('Idempotency-Key', key())
        .expect(422);
      expect(unknown.body.error.code).toBe('item_not_in_purchase');
      // Le solde de la dette tient compte du retour : on ne peut pas payer plus que le reste dû.
      const acc = await account('500.00');
      const tooMuch = await h
        .post(owner, `/purchases/${p.id}/payments`, { accountId: acc.id, amount: '60.01' })
        .set('Idempotency-Key', key())
        .expect(422);
      expect(tooMuch.body.error.code).toBe('payment_exceeds_due');
    });

    it('achat soldé : le retour exige un compte de remboursement ; marchandise déjà vendue : refus', async () => {
      const s = await supplier();
      const v = await product('5.00', null);
      const acc = await account('500.00');
      const p = await purchase(s, v, '2', '10.00', { accountId: acc.id, amount: '20.00' });
      const noAcc = await h
        .post(owner, `/purchases/${p.id}/returns`, {
          reason: 'x',
          items: [{ variantId: v, quantity: '1' }],
        })
        .set('Idempotency-Key', key())
        .expect(422);
      expect(noAcc.body.error.code).toBe('refund_account_required');
      const ok = await h
        .post(owner, `/purchases/${p.id}/returns`, {
          reason: 'x',
          items: [{ variantId: v, quantity: '1' }],
          refundAccountId: acc.id,
        })
        .set('Idempotency-Key', key())
        .expect(201);
      expect(ok.body.refunded).toBe('10.0000');
      expect(ok.body.due).toBe('0.0000');
      expect(await accBalance(acc.id)).toBe('490.0000');

      // Sortie du stock par un autre moyen : le retour ne peut pas rendre le solde négatif.
      await h
        .post(owner, '/stock/movements', {
          branchId,
          variantId: v,
          type: 'loss',
          quantity: '1',
          reason: 'perte',
        })
        .expect(201);
      const blocked = await h
        .post(owner, `/purchases/${p.id}/returns`, {
          reason: 'x',
          items: [{ variantId: v, quantity: '1' }],
          refundAccountId: acc.id,
        })
        .set('Idempotency-Key', key())
        .expect(409);
      expect(blocked.body.error.code).toBe('insufficient_stock');
      expect(await accBalance(acc.id)).toBe('490.0000');
    });

    it('rapport des achats : retourné et reste dû nets', async () => {
      const s = await supplier();
      const v = await product('5.00', null);
      const p = await purchase(s, v, '10', '10.00');
      await h
        .post(owner, `/purchases/${p.id}/returns`, {
          reason: 'x',
          items: [{ variantId: v, quantity: '5' }],
        })
        .set('Idempotency-Key', key())
        .expect(201);
      const rep = (await h.get(owner, '/reports/purchases?groupBy=supplier').expect(200)).body;
      const row = rep.rows.find((r: { key: string }) => r.key === s);
      expect(row).toMatchObject({ total: '100.0000', returned: '50.0000', due: '50.0000' });
    });
  });

  describe('balance âgée et exports', () => {
    it('imputation FIFO des règlements sur les plus anciennes écritures', async () => {
      const s = await supplier();
      const ins = (type: string, amount: string, daysAgo: number) =>
        h.sql(
          `INSERT INTO supplier_ledger_entries (tenant_id, supplier_id, type, amount, created_at)
           VALUES ($1, $2, $3, $4, now() - ($5 || ' days')::interval)`,
          [acme.tenantId, s, type, amount, String(daysAgo)],
        );
      await ins('purchase', '100', 100);
      await ins('purchase', '50', 40);
      await ins('purchase', '30', 1);
      await ins('payment', '-120', 0);
      const rep = (await h.get(owner, '/reports/aged-debts?kind=suppliers').expect(200)).body;
      const row = rep.rows.find((r: { key: string }) => r.key === s);
      expect(row).toMatchObject({
        b0: '30.0000',
        b1: '30.0000',
        b2: '0.0000',
        b3: '0.0000',
        total: '60.0000',
      });
      // Un fournisseur soldé n'apparaît pas.
      const s2 = await supplier();
      await h.sql(
        `INSERT INTO supplier_ledger_entries (tenant_id, supplier_id, type, amount) VALUES ($1,$2,'purchase',10), ($1,$2,'payment',-10)`,
        [acme.tenantId, s2],
      );
      const rep2 = (await h.get(owner, '/reports/aged-debts?kind=suppliers').expect(200)).body;
      expect(rep2.rows.some((r: { key: string }) => r.key === s2)).toBe(false);
      // À une date d'arrêté ancienne, seules les écritures antérieures comptent.
      const past = new Date(Date.now() - 60 * 86_400_000).toISOString().slice(0, 10);
      const old = (
        await h.get(owner, `/reports/aged-debts?kind=suppliers&asOf=${past}`).expect(200)
      ).body;
      expect(old.rows.find((r: { key: string }) => r.key === s)).toMatchObject({
        total: '100.0000',
      });
    });

    it('aucun client d’une autre entreprise dans la balance âgée', async () => {
      const g = (await h.post(gOwner, '/customers', { name: `Autre ${uniq()}` }).expect(201)).body;
      const rep = (await h.get(owner, '/reports/aged-debts?kind=customers').expect(200)).body;
      expect(rep.rows.some((r: { key: string }) => r.key === g.id)).toBe(false);
    });

    it('exports xlsx et pdf : types, noms de fichier, contenu', async () => {
      const x = await h
        .get(owner, '/reports/purchases?format=xlsx')
        .buffer(true)
        .parse((res, cb) => {
          const chunks: Buffer[] = [];
          res.on('data', (c: Buffer) => chunks.push(c));
          res.on('end', () => cb(null, Buffer.concat(chunks)));
        })
        .expect(200);
      expect(x.headers['content-type']).toContain('spreadsheetml.sheet');
      expect(x.headers['content-disposition']).toContain('.xlsx');
      expect((x.body as Buffer).subarray(0, 2).toString()).toBe('PK');
      const p = await h
        .get(owner, '/reports/aged-debts?format=pdf')
        .buffer(true)
        .parse((res, cb) => {
          const chunks: Buffer[] = [];
          res.on('data', (c: Buffer) => chunks.push(c));
          res.on('end', () => cb(null, Buffer.concat(chunks)));
        })
        .expect(200);
      expect(p.headers['content-type']).toBe('application/pdf');
      expect((p.body as Buffer).subarray(0, 5).toString()).toBe('%PDF-');
      await h.get(owner, '/reports/sales?format=docx').expect(400);
      const nobody = await h.userWith(owner, acme, ['sales.view']);
      await h.get(nobody.token, '/reports/aged-debts').expect(403);
    });
  });

  describe('virements entre comptes', () => {
    it('déplace le solde, refuse un solde insuffisant et le même compte, rejeu sans effet', async () => {
      const a = await account('100.00');
      const b = await account('0');
      const k = key();
      const body = {
        fromAccountId: a.id,
        toAccountId: b.id,
        amount: '60.00',
        note: 'Dépôt banque',
      };
      const r = await h
        .post(owner, '/finance/transfers', body)
        .set('Idempotency-Key', k)
        .expect(201);
      expect(r.body.amount).toBe('60.0000');
      expect(await accBalance(a.id)).toBe('40.0000');
      expect(await accBalance(b.id)).toBe('60.0000');
      const replay = await h
        .post(owner, '/finance/transfers', body)
        .set('Idempotency-Key', k)
        .expect(201);
      expect(replay.body.replayed).toBe(true);
      expect(await accBalance(a.id)).toBe('40.0000');
      const conflict = await h
        .post(owner, '/finance/transfers', { ...body, amount: '1.00' })
        .set('Idempotency-Key', k)
        .expect(422);
      expect(conflict.body.error.code).toBe('idempotency_conflict');

      const poor = await h
        .post(owner, '/finance/transfers', { ...body, amount: '40.01' })
        .set('Idempotency-Key', key())
        .expect(409);
      expect(poor.body.error.code).toBe('insufficient_funds');
      const same = await h
        .post(owner, '/finance/transfers', {
          fromAccountId: a.id,
          toAccountId: a.id,
          amount: '1.00',
        })
        .set('Idempotency-Key', key())
        .expect(422);
      expect(same.body.error.code).toBe('same_account');
      const list = await h.get(owner, '/finance/transfers').expect(200);
      expect(list.body.total).toBeGreaterThanOrEqual(1);
    });

    it('virements simultanés : jamais plus que le solde', async () => {
      const a = await account('100.00');
      const b = await account('0');
      const res = await Promise.all(
        [1, 2, 3, 4].map(() =>
          h
            .post(owner, '/finance/transfers', {
              fromAccountId: a.id,
              toAccountId: b.id,
              amount: '40.00',
            })
            .set('Idempotency-Key', key()),
        ),
      );
      expect(res.filter((r) => r.status === 201)).toHaveLength(2);
      expect(await accBalance(a.id)).toBe('20.0000');
      expect(await accBalance(b.id)).toBe('80.0000');
    });

    it('compte d’une autre entreprise : introuvable', async () => {
      const a = await account('100.00');
      const g = (
        await h.post(gOwner, '/finance/accounts', { name: `G ${uniq()}`, kind: 'cash' }).expect(201)
      ).body;
      await h
        .post(owner, '/finance/transfers', {
          fromAccountId: a.id,
          toAccountId: g.id,
          amount: '1.00',
        })
        .set('Idempotency-Key', key())
        .expect(404);
    });
  });

  describe('transferts de stock entre succursales', () => {
    it('sortie à la source, entrée à destination, journal de mouvements, rejeu sans effet', async () => {
      const second = (
        await h
          .post(owner, '/branches', { code: `T2-${uniq()}`.slice(0, 32), name: 'Dépôt' })
          .expect(201)
      ).body.id as string;
      const v = await product('5.00', '10');
      const k = key();
      const body = {
        fromBranchId: branchId,
        toBranchId: second,
        items: [{ variantId: v, quantity: '4' }],
      };
      const r = await h.post(owner, '/stock-transfers', body).set('Idempotency-Key', k).expect(201);
      expect(r.body.number).toMatch(/^T-.+-000001$/);
      expect(await stockOf(v)).toBe('6.000');
      expect(await stockOf(v, second)).toBe('4.000');
      const replay = await h
        .post(owner, '/stock-transfers', body)
        .set('Idempotency-Key', k)
        .expect(201);
      expect(replay.body.replayed).toBe(true);
      expect(await stockOf(v)).toBe('6.000');

      const mv = await h.sql<{ type: string; quantity_delta: string }>(
        `SELECT type::text, quantity_delta FROM stock_movements WHERE tenant_id = $1 AND variant_id = $2 AND reference = $3 ORDER BY quantity_delta`,
        [acme.tenantId, v, r.body.number],
      );
      expect(mv.map((m) => m.type)).toEqual(['transfer_out', 'transfer_in']);

      const poor = await h
        .post(owner, '/stock-transfers', { ...body, items: [{ variantId: v, quantity: '7' }] })
        .set('Idempotency-Key', key())
        .expect(409);
      expect(poor.body.error.code).toBe('insufficient_stock');
      expect(await stockOf(v)).toBe('6.000');
      expect(await stockOf(v, second)).toBe('4.000');
      const same = await h
        .post(owner, '/stock-transfers', { ...body, toBranchId: branchId })
        .set('Idempotency-Key', key())
        .expect(422);
      expect(same.body.error.code).toBe('same_branch');
      const get = await h.get(owner, `/stock-transfers/${r.body.id}`).expect(200);
      expect(get.body.items).toHaveLength(1);
      await h.get(gOwner, `/stock-transfers/${r.body.id}`).expect(404);
    });
  });

  describe('bons de commande', () => {
    it('brouillon → envoyé → reçu (devient un achat) ; annulation ; statuts figés', async () => {
      const s = await supplier();
      const v = await product('5.00', null);
      const acc = await account('500.00');
      const k = key();
      const body = {
        supplierId: s,
        branchId,
        expectedDate: '2027-01-15',
        items: [{ variantId: v, quantity: '10', unitCost: '8.00' }],
      };
      const o = await h.post(owner, '/purchase-orders', body).set('Idempotency-Key', k).expect(201);
      expect(o.body).toMatchObject({
        status: 'draft',
        total: '80.0000',
        expectedDate: '2027-01-15',
      });
      expect(o.body.number).toMatch(/^BC-.+-000001$/);
      expect(
        (await h.post(owner, '/purchase-orders', body).set('Idempotency-Key', k).expect(201)).body
          .replayed,
      ).toBe(true);

      // Un brouillon ne se reçoit pas.
      const early = await h
        .post(owner, `/purchase-orders/${o.body.id}/receive`, {})
        .set('Idempotency-Key', key())
        .expect(409);
      expect(early.body.error.code).toBe('order_status_conflict');
      await h.post(owner, `/purchase-orders/${o.body.id}/send`).expect(201);
      expect(await stockOf(v)).toBeUndefined();

      const rk = key();
      const rec = await h
        .post(owner, `/purchase-orders/${o.body.id}/receive`, {
          invoiceRef: 'F-9',
          payments: [{ accountId: acc.id, amount: '30.00' }],
        })
        .set('Idempotency-Key', rk)
        .expect(201);
      expect(rec.body.order.status).toBe('received');
      expect(rec.body.purchase).toMatchObject({
        total: '80.0000',
        paid: '30.0000',
        due: '50.0000',
      });
      expect(await stockOf(v)).toBe('10.000');
      expect(await accBalance(acc.id)).toBe('470.0000');
      const replay = await h
        .post(owner, `/purchase-orders/${o.body.id}/receive`, {
          invoiceRef: 'F-9',
          payments: [{ accountId: acc.id, amount: '30.00' }],
        })
        .set('Idempotency-Key', rk)
        .expect(201);
      expect(replay.body.replayed).toBe(true);
      expect(await stockOf(v)).toBe('10.000');
      const twice = await h
        .post(owner, `/purchase-orders/${o.body.id}/receive`, {})
        .set('Idempotency-Key', key())
        .expect(409);
      expect(twice.body.error.code).toBe('order_status_conflict');
      await h.post(owner, `/purchase-orders/${o.body.id}/cancel`).expect(409);

      const o2 = await h
        .post(owner, '/purchase-orders', {
          ...body,
          items: [{ variantId: v, quantity: '1', unitCost: '8.00' }],
        })
        .set('Idempotency-Key', key())
        .expect(201);
      await h.post(owner, `/purchase-orders/${o2.body.id}/cancel`).expect(201);
      const cancelled = await h.post(owner, `/purchase-orders/${o2.body.id}/send`).expect(409);
      expect(cancelled.body.error.code).toBe('order_status_conflict');
      const list = await h.get(owner, '/purchase-orders?status=received').expect(200);
      expect(list.body.items.some((x: { id: string }) => x.id === o.body.id)).toBe(true);
      await h.get(gOwner, `/purchase-orders/${o.body.id}`).expect(404);
    });

    it('réception simultanée : un seul achat', async () => {
      const s = await supplier();
      const v = await product('5.00', null);
      const o = await h
        .post(owner, '/purchase-orders', {
          supplierId: s,
          branchId,
          items: [{ variantId: v, quantity: '3', unitCost: '2.00' }],
        })
        .set('Idempotency-Key', key())
        .expect(201);
      await h.post(owner, `/purchase-orders/${o.body.id}/send`).expect(201);
      const res = await Promise.all(
        [1, 2, 3].map(() =>
          h.post(owner, `/purchase-orders/${o.body.id}/receive`, {}).set('Idempotency-Key', key()),
        ),
      );
      expect(res.filter((r) => r.status === 201)).toHaveLength(1);
      expect(await stockOf(v)).toBe('3.000');
    });

    it('le statut ne peut changer que par les transitions prévues (garde en base)', async () => {
      const s = await supplier();
      const v = await product('5.00', null);
      const o = await h
        .post(owner, '/purchase-orders', {
          supplierId: s,
          branchId,
          items: [{ variantId: v, quantity: '1', unitCost: '2.00' }],
        })
        .set('Idempotency-Key', key())
        .expect(201);
      await expect(
        h.sql(`UPDATE purchase_orders SET status = 'received' WHERE id = $1`, [o.body.id]),
      ).rejects.toThrow();
      await expect(
        h.sql(`UPDATE purchase_orders SET total = 1 WHERE id = $1`, [o.body.id]),
      ).rejects.toThrow();
      await expect(
        h.sql(`DELETE FROM purchase_orders WHERE id = $1`, [o.body.id]),
      ).rejects.toThrow();
    });
  });

  describe('fidélité', () => {
    let cashMethod: string;
    const sell = (body: object, k = key()) =>
      h.post(owner, '/sales', body).set('Idempotency-Key', k);
    const points = async (customerId: string) =>
      (await h.get(owner, `/customers/${customerId}/loyalty`).expect(200)).body.balance as number;

    it('programme inactif : aucun moyen « points », aucun gain ; activation crée le moyen', async () => {
      const methods = (await h.get(owner, '/payment-methods').expect(200)).body as Array<{
        id: string;
        code: string;
      }>;
      cashMethod = methods.find((m) => m.code === 'cash')!.id;
      expect(methods.some((m) => m.code === 'loyalty')).toBe(false);
      expect((await h.get(owner, '/loyalty/program').expect(200)).body.enabled).toBe(false);
      await h.post(owner, '/cash-sessions', { branchId, openingFloat: '100.00' }).expect(201);

      const nobody = await h.userWith(owner, acme, ['customers.view']);
      await h.get(nobody.token, '/loyalty/program').expect(200);
      await h
        .put(nobody.token, '/loyalty/program', {
          enabled: true,
          spendPerPoint: '10',
          pointValue: '5',
        })
        .expect(403);
      await h
        .put(owner, '/loyalty/program', { enabled: true, spendPerPoint: '0', pointValue: '5' })
        .expect(400);
      const on = await h
        .put(owner, '/loyalty/program', {
          enabled: true,
          spendPerPoint: '10.00',
          pointValue: '5.00',
        })
        .expect(200);
      expect(on.body).toMatchObject({
        enabled: true,
        spendPerPoint: '10.0000',
        pointValue: '5.0000',
        version: 1,
      });
      const after = (await h.get(owner, '/payment-methods').expect(200)).body as Array<{
        code: string;
        isActive: boolean;
      }>;
      expect(after.find((m) => m.code === 'loyalty')?.isActive).toBe(true);
    });

    it('gain à la vente, utilisation de points, annulation et retour', async () => {
      const v = await product('5.00', '50');
      const methods = (await h.get(owner, '/payment-methods').expect(200)).body as Array<{
        id: string;
        code: string;
      }>;
      const loyaltyMethod = methods.find((m) => m.code === 'loyalty')!.id;
      const c = (await h.post(owner, '/customers', { name: `Fidèle ${uniq()}` }).expect(201)).body
        .id as string;

      // Vente 1 : 4 × 30 = 120 en espèces → 12 points.
      const s1 = await sell({
        lines: [{ variantId: v, quantity: '4' }],
        payments: [{ methodId: cashMethod, amount: '120.00' }],
        customerId: c,
      }).expect(201);
      expect(await points(c)).toBe(12);

      // Sans client, ou plus de points que le solde, ou montant non multiple de la valeur du point : refus.
      const noCustomer = await sell({
        lines: [{ variantId: v, quantity: '1' }],
        payments: [{ methodId: loyaltyMethod, amount: '30.00' }],
      }).expect(422);
      expect(noCustomer.body.error.code).toBe('customer_required');
      const tooMuch = await sell({
        lines: [{ variantId: v, quantity: '4' }],
        payments: [
          { methodId: loyaltyMethod, amount: '100.00' },
          { methodId: cashMethod, amount: '20.00' },
        ],
        customerId: c,
      }).expect(409);
      expect(tooMuch.body.error.code).toBe('insufficient_points');
      const bad = await sell({
        lines: [{ variantId: v, quantity: '2' }],
        payments: [
          { methodId: loyaltyMethod, amount: '7.00' },
          { methodId: cashMethod, amount: '53.00' },
        ],
        customerId: c,
      }).expect(422);
      expect(bad.body.error.code).toBe('loyalty_amount_invalid');
      expect(await points(c)).toBe(12);

      // Vente 2 : 60 = 25 en points (5 pts) + 35 espèces (gain 3).
      const s2 = await sell({
        lines: [{ variantId: v, quantity: '2' }],
        payments: [
          { methodId: loyaltyMethod, amount: '25.00' },
          { methodId: cashMethod, amount: '35.00' },
        ],
        customerId: c,
      }).expect(201);
      expect(await points(c)).toBe(10);

      // Rejeu de la vente 2 : aucun point en plus.
      // (même clé → même vente)
      // Annulation : gain retiré (−3), points restitués (+5).
      await h.post(owner, `/sales/${s2.body.id}/void`, { reason: 'erreur' }).expect(201);
      expect(await points(c)).toBe(12);

      // Retour d'1 article de la vente 1 (30) : gain retiré au prorata (−3).
      await h
        .post(owner, `/sales/${s1.body.id}/returns`, {
          reason: 'retour',
          refundMethodId: cashMethod,
          lines: [{ saleLineId: s1.body.lines[0].id, quantity: '1' }],
        })
        .set('Idempotency-Key', key())
        .expect(201);
      expect(await points(c)).toBe(9);

      const hist = (await h.get(owner, `/customers/${c}/loyalty`).expect(200)).body;
      expect(hist.balanceValue).toBe('45.0000');
      expect(hist.items.map((e: { type: string }) => e.type).sort()).toEqual(
        ['earn', 'earn', 'earn_return', 'earn_void', 'redeem', 'redeem_void'].sort(),
      );
    });

    it('rejeu d’une vente avec points : aucun effet en double', async () => {
      const v = await product('5.00', '10');
      const methods = (await h.get(owner, '/payment-methods').expect(200)).body as Array<{
        id: string;
        code: string;
      }>;
      const loyaltyMethod = methods.find((m) => m.code === 'loyalty')!.id;
      const c = (await h.post(owner, '/customers', { name: `Fidèle ${uniq()}` }).expect(201)).body
        .id as string;
      await h
        .post(owner, `/customers/${c}/loyalty/adjust`, { points: 10, note: 'bienvenue' })
        .expect(201);
      const k = key();
      const body = {
        lines: [{ variantId: v, quantity: '1' }],
        payments: [{ methodId: loyaltyMethod, amount: '30.00' }],
        customerId: c,
      };
      const a = await sell(body, k).expect(201);
      const b = await sell(body, k);
      expect(b.body.id).toBe(a.body.id);
      expect(await points(c)).toBe(4); // 10 − 6 ; rien à gagner (tout payé en points)
    });

    it('ajustement manuel : motif obligatoire, solde jamais négatif ; isolation entre entreprises', async () => {
      const c = (await h.post(owner, '/customers', { name: `Fidèle ${uniq()}` }).expect(201)).body
        .id as string;
      await h.post(owner, `/customers/${c}/loyalty/adjust`, { points: 5 }).expect(400);
      await h.post(owner, `/customers/${c}/loyalty/adjust`, { points: 0, note: 'x' }).expect(422);
      await h.post(owner, `/customers/${c}/loyalty/adjust`, { points: -1, note: 'x' }).expect(409);
      await h
        .post(owner, `/customers/${c}/loyalty/adjust`, { points: 7, note: 'geste commercial' })
        .expect(201);
      expect(await points(c)).toBe(7);
      await h.get(gOwner, `/customers/${c}/loyalty`).expect(404);
      await h.post(gOwner, `/customers/${c}/loyalty/adjust`, { points: 1, note: 'x' }).expect(404);
    });

    it('désactiver le programme désactive le moyen de paiement ; les points restent', async () => {
      await h
        .put(owner, '/loyalty/program', {
          enabled: false,
          spendPerPoint: '10.00',
          pointValue: '5.00',
        })
        .expect(200);
      const m = (await h.get(owner, '/payment-methods').expect(200)).body as Array<{
        code: string;
        isActive: boolean;
      }>;
      // La liste des moyens n'expose que les moyens actifs (ou les marque inactifs).
      expect(m.find((x) => x.code === 'loyalty')?.isActive ?? false).toBe(false);
      const v = await product('5.00', '5');
      const c = (await h.post(owner, '/customers', { name: `X ${uniq()}` }).expect(201)).body
        .id as string;
      await sell({
        lines: [{ variantId: v, quantity: '1' }],
        payments: [{ methodId: cashMethod, amount: '30.00' }],
        customerId: c,
      }).expect(201);
      expect(await points(c)).toBe(0); // programme inactif : aucun gain
    });
  });

  describe('multi-devise (paiements clients)', () => {
    const sell = (body: object, k = key()) =>
      h.post(owner, '/sales', body).set('Idempotency-Key', k);

    it('refuse sans taux, convertit au dernier taux, enregistre devise/taux, rejoue sans erreur', async () => {
      const methods = (await h.get(owner, '/payment-methods').expect(200)).body as Array<{
        id: string;
        code: string;
        kind: string;
      }>;
      const cash = methods.find((m) => m.kind === 'cash')!.id;
      const v = await product('5.00', '50');
      const base = (await h.get(owner, '/exchange-rates').expect(200)).body.baseCurrency as string;
      const foreign = base === 'USD' ? 'EUR' : 'USD';

      const body = (amount: string, currency?: string) => ({
        lines: [{ variantId: v, quantity: '2' }],
        payments: [{ methodId: cash, amount, ...(currency ? { currency } : {}) }],
      });
      const noRate = await sell(body('10.00', foreign)).expect(422);
      expect(noRate.body.error.code).toBe('rate_missing');

      await h.post(owner, '/exchange-rates', { currency: base, rate: '1' }).expect(422);
      await h.post(owner, '/exchange-rates', { currency: foreign, rate: '0' }).expect(422);
      await h.post(owner, '/exchange-rates', { currency: 'usd', rate: '1' }).expect(400);
      await h.post(owner, '/exchange-rates', { currency: foreign, rate: '6' }).expect(201);
      const rate = (
        await h
          .post(owner, '/exchange-rates', { currency: foreign, rate: '6.5', note: 'marché' })
          .expect(201)
      ).body;
      expect(rate.rate).toBe('6.50000000');

      // 2 × 30 = 60 ; 10 × 6,5 = 65 → monnaie 5 rendue en espèces.
      const k = key();
      const sale = (await sell(body('10.00', foreign), k).expect(201)).body;
      expect(sale.tendered).toBe('65.0000');
      expect(sale.payments[0]).toMatchObject({
        amount: '65.0000',
        currency: foreign,
        foreignAmount: '10.0000',
        exchangeRate: '6.50000000',
      });
      expect(sale.changeGiven).toBe('5.0000');

      // Nouveau taux, même clé : rejeu identique, sans nouvelle vente.
      await h.post(owner, '/exchange-rates', { currency: foreign, rate: '7' }).expect(201);
      const replay = (await sell(body('10.00', foreign), k).expect(200)).body;
      expect(replay.replayed).toBe(true);
      expect(replay.id).toBe(sale.id);

      // Devise de base explicite : accepté comme un paiement ordinaire (pas de champs étrangers).
      const own = (await sell(body('60.00', base)).expect(201)).body;
      expect(own.payments[0].currency).toBeUndefined();

      const latest = (await h.get(owner, '/exchange-rates').expect(200)).body;
      expect(latest.items.find((r: { currency: string }) => r.currency === foreign).rate).toBe(
        '7.00000000',
      );
      const hist = (await h.get(owner, `/exchange-rates/history?currency=${foreign}`).expect(200))
        .body.items;
      expect(hist).toHaveLength(3);

      const nobody = await h.userWith(owner, acme, ['sales.view']);
      await h.post(nobody.token, '/exchange-rates', { currency: foreign, rate: '2' }).expect(403);
      await h.get(nobody.token, '/exchange-rates/history').expect(403);
    });

    it('achats et dépenses payés en devise étrangère : conversion, solde, rejeu', async () => {
      const base = (await h.get(owner, '/exchange-rates').expect(200)).body.baseCurrency as string;
      const foreign = base === 'USD' ? 'EUR' : 'USD';
      await h.post(owner, '/exchange-rates', { currency: foreign, rate: '10' }).expect(201);
      const acc = await account('1000');
      const v = await product('5.00', null);
      const sup = await supplier();

      // Achat 100 (10 × 10), payé 4 en devise étrangère = 40 de base.
      const p = (
        await h
          .post(owner, '/purchases', {
            supplierId: sup,
            branchId,
            items: [{ variantId: v, quantity: '10', unitCost: '10.00' }],
            payments: [{ accountId: acc.id, amount: '4.00', currency: foreign }],
          })
          .set('Idempotency-Key', key())
          .expect(201)
      ).body;
      expect(p.paid).toBe('40.0000');
      expect(await accBalance(acc.id)).toBe('960.0000');

      // Règlement du reste (60) en devise étrangère : 6 × 10 ; rejeu après changement de taux.
      const k = key();
      const pay = () =>
        h
          .post(owner, `/purchases/${p.id}/payments`, {
            accountId: acc.id,
            amount: '6.00',
            currency: foreign,
          })
          .set('Idempotency-Key', k);
      expect((await pay().expect(201)).body.due).toBe('0.0000');
      await h.post(owner, '/exchange-rates', { currency: foreign, rate: '11' }).expect(201);
      expect((await pay().expect(201)).body.replayed).toBe(true);
      expect(await accBalance(acc.id)).toBe('900.0000');
      const rows = await h.sql<{ currency: string; foreign_amount: string; exchange_rate: string }>(
        `SELECT currency, foreign_amount, exchange_rate FROM purchase_payments WHERE currency IS NOT NULL ORDER BY created_at`,
      );
      expect(rows.map((r) => Number(r.foreign_amount))).toEqual([4, 6]);
      expect(rows.map((r) => Number(r.exchange_rate))).toEqual([10, 10]);

      // Dépense de 2 en devise étrangère au taux 11 = 22.
      const cat = (
        await h.post(owner, '/expense-categories', { name: `Cat ${uniq()}` }).expect(201)
      ).body.id as string;
      const ke = key();
      const exp = (
        await h
          .post(owner, '/expenses', {
            categoryId: cat,
            accountId: acc.id,
            amount: '2.00',
            currency: foreign,
            description: 'Transport',
          })
          .set('Idempotency-Key', ke)
          .expect(201)
      ).body;
      expect(exp).toMatchObject({ amount: '22.0000', currency: foreign, foreignAmount: '2.0000' });
      expect(await accBalance(acc.id)).toBe('878.0000');
      await h
        .post(owner, '/expenses', {
          categoryId: cat,
          accountId: acc.id,
          amount: '2.00',
          currency: 'GBP',
          description: 'Sans taux',
        })
        .set('Idempotency-Key', key())
        .expect(422);
    });

    it('les taux sont isolés par commerce et en ajout seul', async () => {
      const g = (await h.get(gOwner, '/exchange-rates').expect(200)).body;
      expect(g.items).toHaveLength(0);
      await expect(h.sql(`UPDATE exchange_rates SET rate = 1`)).rejects.toThrow();
      await expect(h.sql(`DELETE FROM exchange_rates`)).rejects.toThrow();
    });
  });

  describe('isolation et immuabilité', () => {
    const tables = [
      'purchase_returns',
      'purchase_return_items',
      'account_transfers',
      'stock_transfers',
      'stock_transfer_items',
      'purchase_orders',
      'purchase_order_items',
      'loyalty_programs',
      'loyalty_entries',
      'exchange_rates',
    ];
    it('RLS forcée et tenant_id sur toutes les tables', async () => {
      const rows = await h.sql<{
        relname: string;
        relrowsecurity: boolean;
        relforcerowsecurity: boolean;
      }>(
        `SELECT relname, relrowsecurity, relforcerowsecurity FROM pg_class WHERE relname = ANY($1)`,
        [tables],
      );
      expect(rows).toHaveLength(tables.length);
      for (const r of rows)
        expect([r.relname, r.relrowsecurity, r.relforcerowsecurity]).toEqual([
          r.relname,
          true,
          true,
        ]);
      const cols = await h.sql(
        `SELECT table_name FROM information_schema.columns WHERE column_name = 'tenant_id' AND table_name = ANY($1)`,
        [tables],
      );
      expect(cols).toHaveLength(tables.length);
    });

    it('les journaux sont en ajout seul', async () => {
      for (const t of [
        'purchase_returns',
        'purchase_return_items',
        'account_transfers',
        'stock_transfers',
        'stock_transfer_items',
        'purchase_order_items',
      ]) {
        await expect(h.sql(`UPDATE ${t} SET tenant_id = tenant_id`)).rejects.toThrow();
        await expect(h.sql(`DELETE FROM ${t}`)).rejects.toThrow();
      }
    });

    it('chaque route exige sa permission', async () => {
      const nobody = await h.userWith(owner, acme, ['sales.view']);
      await h.get(nobody.token, '/purchase-orders').expect(403);
      await h.post(nobody.token, '/purchase-orders', {}).expect(403);
      await h
        .post(nobody.token, `/purchases/${'0'.repeat(8)}-0000-4000-8000-${'0'.repeat(12)}/void`, {
          reason: 'x',
        })
        .expect(403);
      await h.get(nobody.token, '/stock-transfers').expect(403);
      await h.post(nobody.token, '/finance/transfers', {}).expect(403);
    });
  });
});
