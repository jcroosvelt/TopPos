import { ApiHarness, Tenant, uniq } from './api-harness';

interface Table {
  title: string;
  currency: string;
  columns: Array<{ key: string; label: string; type: string }>;
  rows: Array<Record<string, string | number | null>>;
  totals: Record<string, string | number | null>;
  truncated: boolean;
  notes: string[];
}

describe('API Phase 6 — rapports, tableau de bord, exports, alertes (PostgreSQL réel, RLS active)', () => {
  const h = new ApiHarness();
  let t: Tenant;
  let other: Tenant;
  let owner: string;
  let otherOwner: string;
  let branchId: string;
  let today: string;
  let from: string;
  let to: string;
  let vA: string;
  let vB: string;
  let customerId: string;
  let supplierId: string;
  let saleOneId: string;
  const key = () => `k-${uniq()}-abcdef`;
  const range = () => `from=${from}&to=${to}`;
  const rep = async (path: string, token = owner) =>
    (await h.get(token, path).expect(200)).body as Table;

  beforeAll(async () => {
    await h.start();
    t = await h.provision('rpt');
    other = await h.provision('rptb');
    owner = await h.activate(t);
    otherOwner = await h.activate(other);
    branchId = (await h.get(owner, '/branches').expect(200)).body[0].id;
    const unit = (await h.get(owner, '/units').expect(200)).body.find(
      (u: { code: string }) => u.code === 'pce',
    ).id;
    const methods = (await h.get(owner, '/payment-methods').expect(200)).body as Array<{
      id: string;
      code: string;
    }>;
    const cash = methods.find((m) => m.code === 'cash')!.id;
    const now = new Date();
    today = now.toISOString().slice(0, 10);
    from = new Date(now.getTime() - 86_400_000).toISOString().slice(0, 10);
    to = new Date(now.getTime() + 86_400_000).toISOString().slice(0, 10);

    const cat = (await h.post(owner, '/categories', { name: 'Boissons' }).expect(201)).body;
    const pa = await h
      .post(owner, '/products', {
        name: 'Eau',
        unitId: unit,
        categoryId: cat.id,
        variants: [{ salePrice: '10.00', costPrice: '4.00' }],
      })
      .expect(201);
    vA = pa.body.variants[0].id;
    // Nom commençant par « = » : doit être neutralisé dans les exports CSV.
    const pb = await h
      .post(owner, '/products', {
        name: '=Cadeau',
        unitId: unit,
        variants: [{ salePrice: '25.00', costPrice: '10.00', minStock: '5' }],
      })
      .expect(201);
    vB = pb.body.variants[0].id;
    for (const [v, q] of [
      [vA, '100'],
      [vB, '3'],
    ]) {
      await h
        .post(owner, '/stock/movements', { branchId, variantId: v, type: 'initial', quantity: q })
        .expect(201);
    }
    await h.post(owner, '/cash-sessions', { branchId, openingFloat: '100.00' }).expect(201);
    customerId = (
      await h.post(owner, '/customers', { name: 'Client R', creditLimit: '100.00' }).expect(201)
    ).body.id;
    const sell = (body: object) =>
      h.post(owner, '/sales', body).set('Idempotency-Key', key()).expect(201);

    // S1 : 3 × 10 = 30, payé 30.
    const s1 = await sell({
      lines: [{ variantId: vA, quantity: '3' }],
      payments: [{ methodId: cash, amount: '30.00' }],
    });
    saleOneId = s1.body.id;
    // S2 : 2 × 25 = 50, payé 60 → rendu 10.
    await sell({
      lines: [{ variantId: vB, quantity: '2' }],
      payments: [{ methodId: cash, amount: '60.00' }],
    });
    // S3 : 5 × 10 = 50, payé 20, 30 à crédit.
    await sell({
      lines: [{ variantId: vA, quantity: '5' }],
      payments: [{ methodId: cash, amount: '20.00' }],
      customerId,
      onCredit: true,
    });
    // S4 : annulée → exclue des rapports.
    const s4 = await sell({
      lines: [{ variantId: vA, quantity: '1' }],
      payments: [{ methodId: cash, amount: '10.00' }],
    });
    await h.post(owner, `/sales/${s4.body.id}/void`, { reason: 'erreur' }).expect(201);
    // Retour : 1 × 10 sur S1.
    await h
      .post(owner, `/sales/${saleOneId}/returns`, {
        reason: 'test',
        refundMethodId: cash,
        lines: [{ saleLineId: s1.body.lines[0].id, quantity: '1' }],
      })
      .set('Idempotency-Key', key())
      .expect(201);

    // Trésorerie, dépense (120 enregistrée + 40 annulée) et achat (50, payé 20 → dû 30).
    const acc = (
      await h
        .post(owner, '/finance/accounts', { name: 'Banque', kind: 'bank', openingBalance: '1000' })
        .expect(201)
    ).body;
    const ecat = (await h.post(owner, '/expense-categories', { name: 'Loyer' }).expect(201)).body;
    const exp = (amount: string) =>
      h
        .post(owner, '/expenses', {
          categoryId: ecat.id,
          accountId: acc.id,
          amount,
          description: 'Charge',
        })
        .set('Idempotency-Key', key())
        .expect(201);
    await exp('120.00');
    const e2 = await exp('40.00');
    await h.post(owner, `/expenses/${e2.body.id}/void`, { reason: 'doublon' }).expect(201);
    supplierId = (await h.post(owner, '/suppliers', { name: 'Fournisseur R' }).expect(201)).body.id;
    await h
      .post(owner, '/purchases', {
        supplierId,
        branchId,
        items: [{ variantId: vA, quantity: '10', unitCost: '5.00' }],
        payments: [{ accountId: acc.id, amount: '20.00' }],
      })
      .set('Idempotency-Key', key())
      .expect(201);
  });

  afterAll(async () => {
    await h.stop();
  });

  it('ventes par jour : totaux exacts, ventes annulées exclues', async () => {
    const r = await rep(`/reports/sales?groupBy=day&${range()}`);
    expect(r.currency).toBe('HTG');
    expect(r.rows).toHaveLength(1);
    expect(r.rows[0]).toMatchObject({
      key: today,
      count: 3,
      total: '130.0000',
      netExTax: '130.0000',
      credit: '30.0000',
    });
    expect(r.totals).toMatchObject({ count: 3, total: '130.0000', credit: '30.0000' });
  });

  it('ventes par article et par catégorie : mêmes totaux que par jour, marge = net − coût', async () => {
    const byDay = await rep(`/reports/sales?groupBy=day&${range()}`);
    const byProduct = await rep(`/reports/sales?groupBy=product&${range()}`);
    const byCategory = await rep(`/reports/sales?groupBy=category&${range()}`);
    for (const r of [byProduct, byCategory]) {
      expect(r.totals.netExTax).toBe(byDay.totals.netExTax);
      expect(r.totals.total).toBe(byDay.totals.total);
    }
    const eau = byProduct.rows.find((x) => x.label === 'Eau')!;
    expect(eau).toMatchObject({
      quantity: '8.000',
      netExTax: '80.0000',
      cost: '32.0000',
      margin: '48.0000',
    });
    const cadeau = byProduct.rows.find((x) => x.label === '=Cadeau')!;
    expect(cadeau).toMatchObject({ quantity: '2.000', netExTax: '50.0000', cost: '20.0000' });
    expect(byProduct.totals.margin).toBe('78.0000');
    expect(byCategory.rows.map((x) => x.label).sort()).toEqual(['Boissons', 'Sans catégorie']);
  });

  it('ventes par employé et par succursale', async () => {
    const byCashier = await rep(`/reports/sales?groupBy=cashier&${range()}`);
    expect(byCashier.rows).toHaveLength(1);
    expect(byCashier.rows[0]).toMatchObject({
      label: expect.stringContaining('Patron'),
      total: '130.0000',
    });
    const byBranch = await rep(`/reports/sales?groupBy=branch&${range()}`);
    expect(byBranch.rows).toHaveLength(1);
    expect(byBranch.rows[0].key).toBe(branchId);
    expect(byBranch.rows[0].total).toBe('130.0000');
  });

  it('paiements : encaissé net = total des ventes − part à crédit', async () => {
    const r = await rep(`/reports/sales?groupBy=payment&${range()}`);
    const cash = r.rows.find((x) => x.key === 'cash')!;
    expect(cash.received).toBe('110.0000'); // 30 + 60 + 20
    expect(r.rows.find((x) => x.key === '__change')!.received).toBe('-10.0000');
    expect(r.totals.received).toBe('100.0000'); // 130 − 30 de crédit
  });

  it('retours, dépenses (annulées exclues), achats et dettes', async () => {
    const ret = await rep(`/reports/returns?${range()}`);
    expect(ret.totals).toMatchObject({ count: 1, refund: '10.0000' });
    const exp = await rep(`/reports/expenses?groupBy=category&${range()}`);
    expect(exp.rows).toHaveLength(1);
    expect(exp.totals.amount).toBe('120.0000');
    const expDay = await rep(`/reports/expenses?groupBy=day&${range()}`);
    expect(expDay.totals.amount).toBe('120.0000');
    const pur = await rep(`/reports/purchases?groupBy=supplier&${range()}`);
    expect(pur.rows[0]).toMatchObject({
      label: 'Fournisseur R',
      total: '50.0000',
      paid: '20.0000',
      due: '30.0000',
    });
    const purDay = await rep(`/reports/purchases?${range()}`);
    expect(purDay.totals.due).toBe('30.0000');
    const cust = await rep('/reports/debts?kind=customers');
    expect(cust.rows).toHaveLength(1);
    expect(cust.rows[0]).toMatchObject({
      key: customerId,
      balance: '30.0000',
      creditLimit: '100.0000',
    });
    const sup = await rep('/reports/debts?kind=suppliers');
    expect(sup.rows[0]).toMatchObject({ key: supplierId, balance: '30.0000' });
  });

  it('cohérence avec la synthèse financière (même base de calcul)', async () => {
    const sum = (await h.get(owner, `/finance/summary?${range()}`).expect(200)).body;
    const byDay = await rep(`/reports/sales?groupBy=day&${range()}`);
    const ret = await rep(`/reports/returns?${range()}`);
    const exp = await rep(`/reports/expenses?${range()}`);
    const cust = await rep('/reports/debts?kind=customers');
    const sup = await rep('/reports/debts?kind=suppliers');
    // Chiffre d'affaires HT net = ventes HT − remboursements (aucune taxe dans ce jeu de données).
    expect(Number(sum.revenueExTax)).toBe(
      Number(byDay.totals.netExTax) - Number(ret.totals.refund),
    );
    expect(sum.expenses).toBe(exp.totals.amount);
    expect(sum.receivables).toBe(cust.totals.balance);
    expect(sum.payables).toBe(sup.totals.balance);
    const stock = await rep('/reports/stock');
    expect(sum.stockValueAtCost).toBe(stock.totals.value);
  });

  it('stock : seuil, filtre « stock bas », valeur au coût', async () => {
    const all = await rep('/reports/stock');
    expect(all.rows.length).toBeGreaterThanOrEqual(2);
    const low = await rep('/reports/stock?lowOnly=true');
    expect(low.rows.map((x) => x.label)).toEqual(['=Cadeau']);
    expect(low.rows[0]).toMatchObject({ quantity: '1.000', minStock: '5.000', low: 'oui' });
  });

  it('sessions de caisse', async () => {
    const r = await rep(`/reports/cash-sessions?${range()}`);
    expect(r.rows).toHaveLength(1);
    expect(r.rows[0]).toMatchObject({
      status: 'ouverte',
      count: 3,
      sales: '130.0000',
      float: '100.0000',
    });
  });

  it('tableau de bord du jour', async () => {
    const d = (await h.get(owner, '/reports/dashboard').expect(200)).body;
    expect(d).toMatchObject({
      salesCount: 3,
      salesTotal: '130.0000',
      returnsTotal: '10.0000',
      expensesTotal: '120.0000',
      receivables: '30.0000',
      payables: '30.0000',
      lowStockCount: 1,
      openCashSessions: 1,
    });
    expect(d.last7Days).toHaveLength(7);
    expect(d.last7Days[6]).toMatchObject({ day: today, count: 3, total: '130.0000' });
    expect(d.topProducts.map((x: { label: string }) => x.label)).toEqual(['Eau', '=Cadeau']);
    const past = (await h.get(owner, '/reports/dashboard?date=2000-01-01').expect(200)).body;
    expect(past.salesCount).toBe(0);
    expect(past.salesTotal).toBe('0.0000');
  });

  it('notifications calculées', async () => {
    const n = (await h.get(owner, '/notifications').expect(200)).body;
    const codes = n.items.map((i: { code: string }) => i.code);
    expect(codes).toContain('low_stock');
    expect(codes).not.toContain('credit_over_limit');
  });

  it('export CSV : BOM, séparateur « ; », cellules de formule neutralisées', async () => {
    const res = await h
      .get(owner, `/reports/sales?groupBy=product&format=csv&${range()}`)
      .expect(200);
    expect(res.headers['content-type']).toContain('text/csv');
    expect(res.headers['content-disposition']).toContain('attachment');
    const text = res.text ?? Buffer.from(res.body).toString('utf8');
    expect(text.charCodeAt(0)).toBe(0xfeff);
    expect(text).toContain("'=Cadeau");
    expect(text).not.toMatch(/(^|;)=Cadeau/m);
    expect(text.split('\r\n')[0]).toContain('Article;SKU;Quantité');
  });

  it('droits : sans reports.view → 403 ; avec → 200 ; succursale étrangère → 403', async () => {
    const nobody = await h.userWith(owner, t, ['sales.view']);
    for (const p of [
      '/reports/dashboard',
      '/reports/sales',
      '/reports/stock',
      '/reports/debts',
      '/notifications',
    ]) {
      await h.get(nobody.token, p).expect(403);
    }
    const viewer = await h.userWith(owner, t, ['reports.view']);
    await h.get(viewer.token, '/reports/dashboard').expect(200);
    const b2 = (
      await h
        .post(owner, '/branches', { code: `R2-${uniq()}`.slice(0, 32), name: 'Seconde' })
        .expect(201)
    ).body.id;
    const bound = await h.userWith(owner, t, ['reports.view'], b2);
    await h.get(bound.token, `/reports/sales?branchId=${branchId}`).expect(403);
    // Rattaché à la seconde succursale : ne voit pas les ventes de la première.
    const mine = await rep(`/reports/sales?groupBy=day&${range()}`, bound.token);
    expect(mine.rows).toHaveLength(0);
  });

  it('paramètres invalides → 400', async () => {
    await h.get(owner, '/reports/sales?groupBy=nimporte').expect(400);
    await h.get(owner, '/reports/sales?from=hier').expect(400);
    await h.get(owner, '/reports/sales?branchId=pas-un-uuid').expect(400);
    await h.get(owner, '/reports/sales?format=docx').expect(400);
  });

  it('volumétrie : 20 000 ventes (entreprise dédiée), rapports exacts et rapides', async () => {
    // Entreprise séparée : les journaux sont en ajout seul, les lignes insérées ne peuvent pas être supprimées.
    const vt = await h.provision('vol');
    const vOwner = await h.activate(vt);
    const vBranch = (await h.get(vOwner, '/branches').expect(200)).body[0].id as string;
    const unit = (await h.get(vOwner, '/units').expect(200)).body.find(
      (u: { code: string }) => u.code === 'pce',
    ).id;
    const prod = await h
      .post(vOwner, '/products', {
        name: 'Eau',
        unitId: unit,
        variants: [{ salePrice: '10.00', costPrice: '4.00' }],
      })
      .expect(201);
    const variant = prod.body.variants[0].id as string;
    const sess = await h
      .post(vOwner, '/cash-sessions', { branchId: vBranch, openingFloat: '0' })
      .expect(201);
    const cashier = (
      await h.sql<{ cashier_user_id: string }>(
        `SELECT cashier_user_id FROM cash_sessions WHERE id = $1`,
        [sess.body.id],
      )
    )[0]!.cashier_user_id;
    // Pire cas : statistiques du planificateur prises AVANT l'import massif.
    await h.sql('ANALYZE sales, sale_lines, sale_payments');
    await h.sql(
      `WITH ins AS (
         INSERT INTO sales (tenant_id, branch_id, session_id, cashier_user_id, number, status, currency,
                            subtotal, discount_total, tax_total, total, tendered, change_given,
                            idempotency_key, occurred_at)
         SELECT $1, $2, $3, $4, 'VOL-' || g, 'completed', 'HTG', 10, 0, 0, 10, 10, 0,
                'vol-key-' || g, now() - (g % 30) * interval '1 day'
         FROM generate_series(1, 20000) g RETURNING id)
       INSERT INTO sale_lines (tenant_id, sale_id, variant_id, product_name, variant_name, sku, track_stock,
                               quantity, unit_price, cost_price, discount_amount, tax_rate, net_amount,
                               tax_amount, line_total)
       SELECT $1, id, $5, 'Eau', '', 'EAU', false, 1, 10, 4, 0, 0, 10, 0, 10 FROM ins`,
      [vt.tenantId, vBranch, sess.body.id, cashier, variant],
    );
    await h.sql(
      `INSERT INTO sale_payments (tenant_id, sale_id, method_id, method_code, method_kind, amount)
       SELECT s.tenant_id, s.id, m.id, m.code, m.kind, 10 FROM sales s
       JOIN payment_methods m ON m.tenant_id = s.tenant_id AND m.code = 'cash' WHERE s.tenant_id = $1`,
      [vt.tenantId],
    );
    const q = `from=2000-01-01&to=${to}`;
    const t0 = Date.now();
    const days = await rep(`/reports/sales?groupBy=day&${q}`, vOwner);
    const byProduct = await rep(`/reports/sales?groupBy=product&${q}`, vOwner);
    const byCategory = await rep(`/reports/sales?groupBy=category&${q}`, vOwner);
    expect(byCategory.totals.netExTax).toBe(days.totals.netExTax);
    await rep(`/reports/sales?groupBy=payment&${q}`, vOwner);
    await h.get(vOwner, `/finance/summary?${q}`).expect(200);
    const dash = (await h.get(vOwner, '/reports/dashboard').expect(200)).body;
    const ms = Date.now() - t0;
    expect(days.totals.count).toBe(20000);
    expect(days.totals.total).toBe('200000.0000');
    expect(byProduct.totals.netExTax).toBe(days.totals.netExTax);
    expect(byProduct.totals.margin).toBe('120000.0000');
    expect(dash.last7Days).toHaveLength(7);
    expect(ms).toBeLessThan(5000);
  });

  it('fuseau du commerce : les jours suivent le fuseau configuré', async () => {
    const biz = (await h.get(owner, '/business').expect(200)).body;
    const tz = 'Pacific/Kiritimati'; // UTC+14 : le jour local diffère souvent du jour UTC
    await h.patch(owner, '/business', { version: biz.version, timezone: tz }).expect(200);
    const local = new Intl.DateTimeFormat('en-CA', { timeZone: tz }).format(new Date());
    const day = await rep(`/reports/sales?groupBy=day&from=${local}&to=${local}`);
    expect(day.totals.count).toBe(3);
    expect(day.rows[0].key).toBe(local);
    const d = (await h.get(owner, '/reports/dashboard').expect(200)).body;
    expect(d.date).toBe(local);
    expect(d.timezone).toBe(tz);
    expect(d.salesCount).toBe(3);
    await h.patch(owner, '/business', { version: biz.version + 1, timezone: 'UTC' }).expect(200);
  });

  it('isolation entre entreprises : aucune donnée de l’autre tenant', async () => {
    const d = (await h.get(otherOwner, '/reports/dashboard').expect(200)).body;
    expect(d.salesCount).toBe(0);
    expect(d.receivables).toBe('0.0000');
    for (const p of [
      `/reports/sales?groupBy=product&${range()}`,
      `/reports/purchases?${range()}`,
      '/reports/debts?kind=customers',
      `/reports/cash-sessions?${range()}`,
    ]) {
      expect((await rep(p, otherOwner)).rows).toHaveLength(0);
    }
    expect((await h.get(otherOwner, '/notifications').expect(200)).body.items).toEqual([]);
  });
});
