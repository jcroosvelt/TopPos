import { randomUUID } from 'node:crypto';
import { ApiHarness, uniq } from './api-harness';
import { key, SectorShop } from './sector-harness';

describe('Extension restaurant (seule active)', () => {
  const h = new ApiHarness();
  let s: SectorShop;
  let other: SectorShop;
  beforeAll(async () => {
    await h.start();
    s = await new SectorShop(h, ['restaurant']).open();
    other = await new SectorShop(h, ['restaurant']).open();
  });
  afterAll(() => h.stop());

  const table = async () =>
    (
      await h
        .post(s.owner, '/restaurant/tables', { branchId: s.branchId, name: `T${uniq()}` })
        .expect(201)
    ).body as { id: string; version: number };
  const open = async (tableId?: string) =>
    (await h.post(s.owner, '/restaurant/orders', { branchId: s.branchId, tableId }).expect(201))
      .body;
  const add = (orderId: string, items: object[]) =>
    h.post(s.owner, `/restaurant/orders/${orderId}/items`, { items });
  const item = (variantId: string, quantity = '1', extra = {}) => ({
    id: randomUUID(),
    variantId,
    quantity,
    ...extra,
  });
  const bill = (orderId: string, amount: string, items?: object[], k = key(), token = s.owner) =>
    h
      .post(token, `/restaurant/orders/${orderId}/bills`, {
        items,
        payments: [{ methodId: s.cash, amount }],
      })
      .set('Idempotency-Key', k);

  it('parcours complet : table, commande, cuisine, deux additions, table libérée', async () => {
    const plat = await s.product('12.50', '10');
    const jus = await s.product('3.00', '10');
    const t = await table();
    const o = await open(t.id);
    expect(o.number).toMatch(/^C-/);
    const again = await h
      .post(s.owner, '/restaurant/orders', { branchId: s.branchId, tableId: t.id })
      .expect(409);
    expect(again.body.error.code).toBe('table_occupied');

    const items = [item(plat.variantId, '2', { note: 'sans piment' }), item(jus.variantId, '1')];
    await add(o.id, items).expect(200);
    const resent = await add(o.id, items).expect(200); // renvoi réseau : pas de doublon
    expect(resent.body.items).toHaveLength(2);
    expect(resent.body.totalDue).toBe('28.00');
    const sent = await h.post(s.owner, `/restaurant/orders/${o.id}/send`).expect(200);
    expect(sent.body.tickets).toHaveLength(1);
    await h.post(s.owner, `/restaurant/orders/${o.id}/send`).expect(409);
    // Rien n'est vendu tant que rien n'est payé.
    expect(await s.stock(plat.variantId)).toBe('10.000');

    const kitchen = await h.get(s.owner, `/restaurant/kitchen?branchId=${s.branchId}`).expect(200);
    const ticket = kitchen.body.find((k: { orderNumber: string }) => k.orderNumber === o.number);
    expect(ticket.items[0].note).toBe('sans piment');
    const step = (status: string, version: number) =>
      h.patch(s.owner, `/restaurant/kitchen/${ticket.id}`, { status, version });
    await step('ready', 1).expect(200);
    await step('preparing', 2).expect(409);
    await step('served', 1).expect(409);
    const map = await h.get(s.owner, `/restaurant/tables?branchId=${s.branchId}`).expect(200);
    expect(map.body.find((x: { id: string }) => x.id === t.id).openOrder.ready).toBe(true);

    // Addition partagée : un plat, puis le reste.
    const k = key();
    const part = [{ itemId: items[0].id, quantity: '1' }];
    const b1 = await bill(o.id, '20.00', part, k).expect(201);
    expect(b1.body.sale).toMatchObject({ total: '12.5000', changeGiven: '7.5000' });
    expect(b1.body.order.totalDue).toBe('15.50');
    const replay = await bill(o.id, '20.00', part, k).expect(200);
    expect(replay.body.sale.id).toBe(b1.body.sale.id);
    expect(await s.stock(plat.variantId)).toBe('9.000');
    await bill(o.id, '50', [{ itemId: items[0].id, quantity: '2' }]).expect(409);
    await h.post(s.owner, `/restaurant/orders/${o.id}/cancel`, { reason: 'test' }).expect(409);
    const b2 = await bill(o.id, '15.50').expect(201);
    expect(b2.body.order.status).toBe('closed');
    expect(await s.stock(plat.variantId)).toBe('8.000');
    expect(await s.stock(jus.variantId)).toBe('9.000');
    await add(o.id, [item(jus.variantId)]).expect(409);
    await open(t.id);
  });

  it('à emporter payé d’avance : la fermeture envoie en cuisine', async () => {
    const p = await s.product('5.00', '3');
    const o = await open();
    expect(o.kind).toBe('takeaway');
    await add(o.id, [item(p.variantId, '2')]).expect(200);
    const r = await bill(o.id, '10').expect(201);
    expect(r.body.order).toMatchObject({ status: 'closed', totalDue: '0.00' });
    expect(r.body.order.tickets).toHaveLength(1);
  });

  it('paiement refusé (stock) : ni vente, ni quantité réglée', async () => {
    const p = await s.product('5.00', '1');
    const o = await open();
    await add(o.id, [item(p.variantId, '2')]).expect(200);
    await bill(o.id, '10').expect(409);
    const after = await h.get(s.owner, `/restaurant/orders/${o.id}`).expect(200);
    expect(after.body).toMatchObject({ status: 'open', totalDue: '10.00', bills: [] });
  });

  it('deux caisses règlent la même commande en même temps : une seule vente', async () => {
    const p = await s.product('5.00', '9');
    const o = await open();
    await add(o.id, [item(p.variantId, '1')]).expect(200);
    const rs = await Promise.all([bill(o.id, '5'), bill(o.id, '5'), bill(o.id, '5')]);
    expect(rs.map((r) => r.status).sort()).toEqual([201, 409, 409]);
    expect(await s.stock(p.variantId)).toBe('8.000');
  });

  it('annulations : libres avant la cuisine, autorisation après ; déplacement de table', async () => {
    const p = await s.product('5.00', '9');
    const waiter = await h.userWith(s.owner, s.tenant, ['sales.view', 'sales.create']);
    const t1 = await table();
    const t2 = await table();
    const o = await open(t1.id);
    const [a, b, c] = [item(p.variantId), item(p.variantId), item(p.variantId)];
    await add(o.id, [a, b]).expect(200);
    const cancel = (token: string, id: string) =>
      h.post(token, `/restaurant/orders/${o.id}/items/${id}/cancel`, { reason: 'Client parti' });
    await cancel(waiter.token, a.id).expect(200);
    await h.post(s.owner, `/restaurant/orders/${o.id}/send`).expect(200);
    await cancel(waiter.token, b.id).expect(403);
    const r = await cancel(s.owner, b.id).expect(200);
    expect(r.body.tickets[0].status).toBe('cancelled');
    const moved = await h
      .post(s.owner, `/restaurant/orders/${o.id}/move`, { tableId: t2.id, version: r.body.version })
      .expect(200);
    expect(moved.body.table.id).toBe(t2.id);
    await h
      .patch(s.owner, `/restaurant/tables/${t2.id}`, { version: 1, isActive: false })
      .expect(409);
    await add(o.id, [c]).expect(200);
    await h
      .post(waiter.token, `/restaurant/orders/${o.id}/cancel`, { reason: 'Partis' })
      .expect(200);
    await h
      .patch(s.owner, `/restaurant/tables/${t2.id}`, { version: 1, isActive: false })
      .expect(200);
    await h.get(waiter.token, `/restaurant/kitchen?branchId=${s.branchId}`).expect(403);
  });

  it('ouvertures simultanées à la même table : une seule réussit', async () => {
    const t = await table();
    const rs = await Promise.all(
      [1, 2, 3].map(() =>
        h.post(s.owner, '/restaurant/orders', { branchId: s.branchId, tableId: t.id }),
      ),
    );
    expect(rs.map((r) => r.status).sort()).toEqual([201, 409, 409]);
  });

  it('isolation entre entreprises et entre succursales', async () => {
    const p = await s.product('5.00', '9');
    const o = await open();
    const i = item(p.variantId);
    await add(o.id, [i]).expect(200);
    await h.get(other.owner, `/restaurant/orders/${o.id}`).expect(404);
    await h.post(other.owner, `/restaurant/orders/${o.id}/items`, { items: [i] }).expect(404);
    const mine = (
      await h.post(other.owner, '/restaurant/orders', { branchId: other.branchId }).expect(201)
    ).body;
    const op = await other.product('1.00');
    const clash = await h
      .post(other.owner, `/restaurant/orders/${mine.id}/items`, {
        items: [{ ...i, variantId: op.variantId }],
      })
      .expect(409);
    expect(clash.body.error.code).toBe('item_id_taken');
    const b2 = (
      await h.post(s.owner, '/branches', { code: `B${uniq()}`, name: 'Annexe' }).expect(201)
    ).body.id;
    const local = await h.userWith(s.owner, s.tenant, ['sales.create', 'kitchen.manage'], b2);
    await h.get(local.token, `/restaurant/orders/${o.id}`).expect(403);
    await h.get(local.token, `/restaurant/kitchen?branchId=${s.branchId}`).expect(403);
    // Caisse ouverte dans une autre succursale : aucune vente ne reste enregistrée.
    const far = (await h.post(s.owner, '/restaurant/orders', { branchId: b2 }).expect(201)).body;
    await add(far.id, [item(p.variantId)]).expect(200);
    const wrong = await bill(far.id, '5').expect(409);
    expect(wrong.body.error.code).toBe('wrong_branch');
    expect(await s.stock(p.variantId)).toBe('9.000');
  });
});
