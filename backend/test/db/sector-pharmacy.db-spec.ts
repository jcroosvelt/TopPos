import { ApiHarness, uniq } from './api-harness';
import { key, SectorShop } from './sector-harness';

const day = (offset: number) =>
  new Date(Date.now() + offset * 86_400_000).toISOString().slice(0, 10);

describe('Extension pharmacie (seule active)', () => {
  const h = new ApiHarness();
  let s: SectorShop;
  let other: SectorShop;
  beforeAll(async () => {
    await h.start();
    s = await new SectorShop(h, ['pharmacy']).open();
    other = await new SectorShop(h, ['pharmacy']).open();
  });

  /** Invariant : somme des lots = stock, pour TOUS les articles suivis, après tous les scénarios. */
  afterAll(async () => {
    const drift = await h.sql(
      `SELECT i.variant_id, i.quantity, COALESCE(b.q, 0) AS lots
       FROM inventories i
       JOIN product_variants v ON v.id = i.variant_id JOIN products p ON p.id = v.product_id
       LEFT JOIN LATERAL (SELECT SUM(lb.quantity) q FROM lot_balances lb JOIN product_lots l ON l.id = lb.lot_id
         WHERE l.variant_id = i.variant_id AND lb.branch_id = i.branch_id) b ON true
       WHERE p.track_lots AND i.tenant_id = $1 AND i.quantity <> COALESCE(b.q, 0)`,
      [s.tenant.tenantId],
    );
    const ledger = await h.sql(
      `SELECT lb.lot_id FROM lot_balances lb
       WHERE lb.tenant_id = $1 AND lb.quantity <> (SELECT COALESCE(SUM(quantity_delta), 0) FROM lot_movements m
         WHERE m.lot_id = lb.lot_id AND m.branch_id = lb.branch_id)`,
      [s.tenant.tenantId],
    );
    await h.stop();
    expect(drift).toEqual([]);
    expect(ledger).toEqual([]);
  });

  async function drug(price = '10.00') {
    const p = await s.product(price);
    await h
      .put(s.owner, `/pharmacy/products/${p.productId}/lot-tracking`, { enabled: true })
      .expect(200);
    return p;
  }
  const lot = (lotNumber: string, quantity: string, expiryDate: string) => ({
    lotNumber,
    quantity,
    expiryDate,
  });
  const lots = async (variantId: string, extra = '') =>
    (await h.get(s.owner, `/pharmacy/lots?variantId=${variantId}${extra}`).expect(200)).body
      .items as Array<{
      id: string;
      lotNumber: string;
      quantity: string;
      state: string;
      version: number;
    }>;
  const qty = async (variantId: string) =>
    Object.fromEntries((await lots(variantId)).map((l) => [l.lotNumber, l.quantity]));

  it('activation : reprise du stock existant ; retrait refusé tant qu’il reste du stock', async () => {
    const p = await s.product('10.00', '7');
    const path = `/pharmacy/products/${p.productId}/lot-tracking`;
    await h.put(s.owner, path, { enabled: true }).expect(200);
    expect(await qty(p.variantId)).toEqual({ 'STOCK-INITIAL': '7.000' });
    await h.put(s.owner, path, { enabled: false }).expect(409);
    const prod = (await h.get(s.owner, `/products/${p.productId}`).expect(200)).body;
    expect(prod.trackLots).toBe(true);
    await h
      .patch(s.owner, `/products/${p.productId}`, { version: prod.version, trackStock: false })
      .expect(409);
    await s.move(p.variantId, 'issue', '7').expect(201);
    await h.put(s.owner, path, { enabled: false }).expect(200);
  });

  it('entrées : lot et date exigés, somme vérifiée, lot périmé refusé, date cohérente', async () => {
    const p = await drug();
    const code = async (body: object, quantity = '10') =>
      (await s.move(p.variantId, 'receipt', quantity, body)).body.error?.code;
    expect(await code({})).toBe('lot_required');
    expect(await code({ lots: [lot('A', '9', day(90))] })).toBe('lot_quantity_mismatch');
    expect(await code({ lots: [lot('A', '10', day(-2))] })).toBe('lot_expired');
    expect(await code({ lots: [lot('A', '5', day(90)), lot('a', '5', day(90))] })).toBe(
      'duplicate_lot',
    );
    expect(await code({ lots: [lot('A', '10', '2030-02-31')] })).toBe('invalid_expiry_date');
    expect(await code({ lots: [lot('A', '10', day(90))] })).toBeUndefined();
    expect(await code({ lots: [lot('A', '10', day(91))] })).toBe('lot_expiry_mismatch');
    expect(await s.stock(p.variantId)).toBe('10.000');
    const plain = await s.product('1.00');
    const r = await s
      .move(plain.variantId, 'receipt', '1', { lots: [lot('A', '1', day(9))] })
      .expect(422);
    expect(r.body.error.code).toBe('lots_not_tracked');
  });

  it('vente : premier périmé premier sorti, jamais un lot périmé ou bloqué', async () => {
    const p = await drug();
    await s
      .move(p.variantId, 'receipt', '15', {
        lots: [lot('TARD', '5', day(300)), lot('TOT', '5', day(30)), lot('VIEUX', '5', day(5))],
      })
      .expect(201);
    await h.sql(
      `UPDATE product_lots SET expiry_date = current_date - 3 WHERE lot_number = 'VIEUX' AND variant_id = $1`,
      [p.variantId],
    );
    await s.sell([{ variantId: p.variantId, quantity: '6' }], '60').expect(201);
    expect(await qty(p.variantId)).toEqual({ TARD: '4.000', VIEUX: '5.000' });

    const late = (await lots(p.variantId)).find((l) => l.lotNumber === 'TARD')!;
    await h
      .patch(s.owner, `/pharmacy/lots/${late.id}`, {
        version: late.version,
        isBlocked: true,
        reason: 'Rappel fabricant',
      })
      .expect(200);
    const none = await s.sell([{ variantId: p.variantId, quantity: '1' }], '10').expect(409);
    expect(none.body.error.code).toBe('lot_stock_unavailable');
    expect(await s.stock(p.variantId)).toBe('9.000'); // refus : rien n'a bougé
    // La mise au rebut d'un lot périmé précis reste possible.
    const old = (await lots(p.variantId)).find((l) => l.lotNumber === 'VIEUX')!;
    expect(old.state).toBe('expired');
    await s.move(p.variantId, 'loss', '5', { lotId: old.id, reason: 'Périmé' }).expect(201);
    expect(await qty(p.variantId)).toEqual({ TARD: '4.000' });
  });

  it('annulation et retour : la marchandise revient dans ses lots d’origine ; traçabilité client', async () => {
    const p = await drug();
    await s
      .move(p.variantId, 'receipt', '6', {
        lots: [lot('L1', '2', day(20)), lot('L2', '4', day(60))],
      })
      .expect(201);
    const customerId = (
      await h.post(s.owner, '/customers', { name: 'Marie P.', phone: '+50937000000' }).expect(201)
    ).body.id;
    const sale = await s
      .sell([{ variantId: p.variantId, quantity: '3' }], '30', { customerId })
      .expect(201);
    expect(await qty(p.variantId)).toEqual({ L2: '3.000' });
    const l2 = (await lots(p.variantId))[0];
    const trace = await h.get(s.owner, `/pharmacy/lots/${l2.id}/trace`).expect(200);
    const sold = trace.body.movements.find((m: { sale: object | null }) => m.sale);
    expect(sold.sale).toMatchObject({ number: sale.body.number, customer: { name: 'Marie P.' } });
    const stockOnly = await h.userWith(s.owner, s.tenant, ['inventory.view']);
    const hidden = await h.get(stockOnly.token, `/pharmacy/lots/${l2.id}/trace`).expect(200);
    expect(JSON.stringify(hidden.body)).not.toContain('Marie');

    await h
      .post(s.owner, `/sales/${sale.body.id}/returns`, {
        reason: 'Erreur client',
        refundMethodId: s.cash,
        lines: [{ saleLineId: sale.body.lines[0].id, quantity: '1' }],
      })
      .set('Idempotency-Key', key())
      .expect(201);
    expect(await s.stock(p.variantId)).toBe('4.000');

    const sale2 = await s.sell([{ variantId: p.variantId, quantity: '4' }], '40').expect(201);
    expect(await qty(p.variantId)).toEqual({});
    await h.post(s.owner, `/sales/${sale2.body.id}/void`, { reason: 'Erreur' }).expect(201);
    expect(await s.stock(p.variantId)).toBe('4.000');
  });

  it('achats, bons de commande et retours fournisseur portent les lots', async () => {
    const p = await drug();
    const supplierId = (await h.post(s.owner, '/suppliers', { name: `Labo ${uniq()}` }).expect(201))
      .body.id;
    await s.move(p.variantId, 'receipt', '5', { lots: [lot('ANCIEN', '5', day(10))] }).expect(201);
    const items = [{ variantId: p.variantId, quantity: '8', unitCost: '2' }];
    const base = { supplierId, branchId: s.branchId };
    const no = await h
      .post(s.owner, '/purchases', { ...base, items })
      .set('Idempotency-Key', key())
      .expect(422);
    expect(no.body.error.code).toBe('lot_required');
    const buy = await h
      .post(s.owner, '/purchases', {
        ...base,
        items: [{ ...items[0], lots: [lot('ACHAT', '8', day(200))] }],
      })
      .set('Idempotency-Key', key())
      .expect(201);
    // Les écrans de réception et de retour savent quels articles exigent un lot.
    expect(buy.body.items[0].trackLots).toBe(true);
    const bal = await h
      .get(s.owner, `/stock/balances?branchId=${s.branchId}&pageSize=100`)
      .expect(200);
    const row = bal.body.items.find((b: { variantId: string }) => b.variantId === p.variantId);
    expect(row.trackLots).toBe(true);
    // Le retour fournisseur reprend d'abord les lots reçus par CET achat, pas le plus proche.
    await h
      .post(s.owner, `/purchases/${buy.body.id}/returns`, {
        reason: 'Abîmé',
        items: [{ variantId: p.variantId, quantity: '3' }],
      })
      .set('Idempotency-Key', key())
      .expect(201);
    expect(await qty(p.variantId)).toEqual({ ANCIEN: '5.000', ACHAT: '5.000' });

    // Bon de commande : lots exigés à la réception seulement.
    const po = await h
      .post(s.owner, '/purchase-orders', { ...base, items })
      .set('Idempotency-Key', key())
      .expect(201);
    expect(po.body.items[0]).toMatchObject({ trackLots: true, productName: expect.any(String) });
    await h.post(s.owner, `/purchase-orders/${po.body.id}/send`).expect(201);
    const receive = (body: object) =>
      h.post(s.owner, `/purchase-orders/${po.body.id}/receive`, body).set('Idempotency-Key', key());
    expect((await receive({}).expect(422)).body.error.code).toBe('lot_required');
    await receive({ lots: [{ variantId: p.variantId, ...lot('BC', '8', day(300)) }] }).expect(201);
    expect((await qty(p.variantId)).BC).toBe('8.000');
  });

  it('transfert et inventaire : lots conservés, excédent isolé dans un lot bloqué', async () => {
    const p = await drug();
    const toBranchId = (
      await h.post(s.owner, '/branches', { code: `B${uniq()}`, name: 'Annexe' }).expect(201)
    ).body.id;
    await s
      .move(p.variantId, 'receipt', '10', {
        lots: [lot('T1', '4', day(20)), lot('T2', '6', day(50))],
      })
      .expect(201);
    await h
      .post(s.owner, '/stock-transfers', {
        fromBranchId: s.branchId,
        toBranchId,
        items: [{ variantId: p.variantId, quantity: '5' }],
      })
      .set('Idempotency-Key', key())
      .expect(201);
    const there = await lots(p.variantId, `&branchId=${toBranchId}`);
    expect(Object.fromEntries(there.map((l) => [l.lotNumber, l.quantity]))).toEqual({
      T1: '4.000',
      T2: '1.000',
    });
    const count = async (countedQty: string) => {
      const c = await h.post(s.owner, '/stock-counts', { branchId: s.branchId }).expect(201);
      await h
        .put(s.owner, `/stock-counts/${c.body.id}/items`, {
          items: [{ variantId: p.variantId, countedQty }],
        })
        .expect(200);
      await h.post(s.owner, `/stock-counts/${c.body.id}/close`).expect(200);
    };
    await count('7');
    const here = await lots(p.variantId, `&branchId=${s.branchId}`);
    expect(here.find((l) => l.lotNumber === 'ECART-INVENTAIRE')).toMatchObject({
      quantity: '2.000',
      state: 'blocked',
    });
    await count('4');
  });

  it('ventes simultanées : jamais plus que le lot', async () => {
    const p = await drug();
    await s.move(p.variantId, 'receipt', '3', { lots: [lot('C', '3', day(40))] }).expect(201);
    const rs = await Promise.all(
      Array.from({ length: 5 }, () => s.sell([{ variantId: p.variantId, quantity: '1' }], '10')),
    );
    expect(rs.filter((r) => r.status === 201)).toHaveLength(3);
    expect(await s.stock(p.variantId)).toBe('0.000');
  });

  it('liste filtrée, droits et isolation', async () => {
    const p = await drug();
    await s
      .move(p.variantId, 'receipt', '2', {
        lots: [lot('F1', '1', day(10)), lot('F2', '1', day(400))],
      })
      .expect(201);
    expect((await lots(p.variantId, '&status=expiring&days=30')).map((l) => l.lotNumber)).toEqual([
      'F1',
    ]);
    const id = (await lots(p.variantId))[0].id;
    await h.get(other.owner, `/pharmacy/lots/${id}/trace`).expect(404);
    await h
      .patch(other.owner, `/pharmacy/lots/${id}`, { version: 1, isBlocked: true, reason: 'xxx' })
      .expect(404);
    expect((await h.get(other.owner, '/pharmacy/lots').expect(200)).body.total).toBe(0);
    const viewer = await h.userWith(s.owner, s.tenant, ['inventory.view']);
    await h
      .patch(viewer.token, `/pharmacy/lots/${id}`, { version: 1, isBlocked: true, reason: 'xxx' })
      .expect(403);
  });
});
