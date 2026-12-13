// Pruebas de las reglas de negocio contra una base PostgreSQL real (usa DATABASE_URL del .env).
require('dotenv').config();
const test = require('node:test');
const assert = require('node:assert/strict');
const db = require('../config/db');
const PedidoService = require('../services/pedidoService');
const PagoService = require('../services/pagoService');
const { ErrorNegocio } = require('../utils/errores');

const ctx = {};
const falla = (promesa, texto) => assert.rejects(promesa, (e) => e instanceof ErrorNegocio && (!texto || texto.test(e.message)));
const estadoMesa = async () => (await db.query('SELECT estado FROM mesa WHERE id_mesa = $1', [ctx.mesa])).rows[0].estado;

test.before(async () => {
  ctx.usuario = (await db.query(`SELECT id_usuario FROM usuario LIMIT 1`)).rows[0].id_usuario;
  ctx.mesa = (await db.query(`INSERT INTO mesa (numero, capacidad) VALUES (9001, 4) RETURNING id_mesa`)).rows[0].id_mesa;
  ctx.mesaReservada = (await db.query(`INSERT INTO mesa (numero, capacidad, estado) VALUES (9002, 2, 'reservada') RETURNING id_mesa`)).rows[0].id_mesa;
  const cat = (await db.query(`SELECT id_categoria FROM categoria LIMIT 1`)).rows[0].id_categoria;
  ctx.plato = (await db.query(`INSERT INTO plato (id_categoria, nombre, precio) VALUES ($1, 'Plato de prueba', 25.50) RETURNING id_plato`, [cat])).rows[0].id_plato;
  ctx.platoOff = (await db.query(`INSERT INTO plato (id_categoria, nombre, precio, disponible) VALUES ($1, 'Plato agotado', 10, FALSE) RETURNING id_plato`, [cat])).rows[0].id_plato;
});

test.after(async () => {
  await db.query('DELETE FROM pago WHERE id_pedido IN (SELECT id_pedido FROM pedido WHERE id_mesa = ANY($1))', [[ctx.mesa, ctx.mesaReservada]]);
  await db.query('DELETE FROM pedido WHERE id_mesa = ANY($1)', [[ctx.mesa, ctx.mesaReservada]]);
  await db.query('DELETE FROM mesa WHERE id_mesa = ANY($1)', [[ctx.mesa, ctx.mesaReservada]]);
  await db.query('DELETE FROM plato WHERE id_plato = ANY($1)', [[ctx.plato, ctx.platoOff]]);
  await db.end();
});

const nuevo = (items) => PedidoService.crearPedido({ idMesa: ctx.mesa, idUsuario: ctx.usuario, items });

test('CB-14 crearPedido sin platos: rechaza', () => falla(nuevo([]), /al menos un plato/));
test('CB-15 crearPedido con cantidad 0: rechaza', () => falla(nuevo([{ idPlato: ctx.plato, cantidad: 0 }]), /no válida/));
test('CB-16 crearPedido con cantidad 51: rechaza', () => falla(nuevo([{ idPlato: ctx.plato, cantidad: 51 }]), /no válida/));
test('CB-17 crearPedido con cantidad no numérica: rechaza', () => falla(nuevo([{ idPlato: ctx.plato, cantidad: 'abc' }]), /no válida/));
test('CB-18 crearPedido en mesa inexistente: rechaza', () =>
  falla(PedidoService.crearPedido({ idMesa: 99999999, idUsuario: ctx.usuario, items: [{ idPlato: ctx.plato, cantidad: 1 }] }), /no existe/));
test('CB-19 crearPedido en mesa reservada: rechaza', () =>
  falla(PedidoService.crearPedido({ idMesa: ctx.mesaReservada, idUsuario: ctx.usuario, items: [{ idPlato: ctx.plato, cantidad: 1 }] }), /reservada/));

test('CB-20 plato no disponible: rechaza y la transacción no deja pedidos a medias', async () => {
  const antes = (await db.query('SELECT COUNT(*)::int n FROM pedido WHERE id_mesa = $1', [ctx.mesa])).rows[0].n;
  await falla(nuevo([{ idPlato: ctx.plato, cantidad: 1 }, { idPlato: ctx.platoOff, cantidad: 1 }]), /ya no está disponible/);
  const despues = (await db.query('SELECT COUNT(*)::int n FROM pedido WHERE id_mesa = $1', [ctx.mesa])).rows[0].n;
  assert.equal(despues, antes);
  assert.equal(await estadoMesa(), 'libre');
});

test('CB-21 flujo completo: crear, preparar, listo, entregado, cobrar y liberar mesa', async () => {
  const id = await nuevo([{ idPlato: ctx.plato, cantidad: 2, observacion: 'sin picante' }]);
  const { rows } = await db.query('SELECT total, estado FROM pedido WHERE id_pedido = $1', [id]);
  assert.equal(Number(rows[0].total), 51);
  assert.equal(rows[0].estado, 'pendiente');
  assert.equal(await estadoMesa(), 'ocupada');

  await PedidoService.cambiarEstado({ idPedido: id, estado: 'en_preparacion', rol: 'cocina' });
  await PedidoService.cambiarEstado({ idPedido: id, estado: 'listo', rol: 'cocina' });
  await PedidoService.cambiarEstado({ idPedido: id, estado: 'entregado', rol: 'mesero' });

  const pago = await PagoService.cobrar({ idPedido: id, idUsuario: ctx.usuario, metodo: 'efectivo', recibido: 60 });
  assert.equal(pago.cambio, 9);
  assert.equal((await db.query('SELECT estado FROM pedido WHERE id_pedido = $1', [id])).rows[0].estado, 'pagado');
  assert.equal(await estadoMesa(), 'libre');

  await falla(PagoService.cobrar({ idPedido: id, idUsuario: ctx.usuario, metodo: 'qr', recibido: 0 }), /todavía no está listo/);
});

test('CB-22 cambiarEstado: rol sin permiso, estado inválido, pedido inexistente y transición inválida', async () => {
  const id = await nuevo([{ idPlato: ctx.plato, cantidad: 1 }]);
  await falla(PedidoService.cambiarEstado({ idPedido: id, estado: 'entregado', rol: 'cocina' }), /rol no puede/);
  await falla(PedidoService.cambiarEstado({ idPedido: id, estado: 'inventado', rol: 'administrador' }), /no válido/);
  await falla(PedidoService.cambiarEstado({ idPedido: 99999999, estado: 'listo', rol: 'cocina' }), /no existe/);
  await falla(PedidoService.cambiarEstado({ idPedido: id, estado: 'listo', rol: 'cocina' }), /No se puede pasar/);
  await PedidoService.cambiarEstado({ idPedido: id, estado: 'cancelado', rol: 'mesero' });
  assert.equal(await estadoMesa(), 'libre');
});

test('CB-23 cobrar: pedido inexistente, pedido pendiente y efectivo insuficiente', async () => {
  await falla(PagoService.cobrar({ idPedido: 99999999, idUsuario: ctx.usuario, metodo: 'qr', recibido: 0 }), /no existe/);
  const id = await nuevo([{ idPlato: ctx.plato, cantidad: 1 }]);
  await falla(PagoService.cobrar({ idPedido: id, idUsuario: ctx.usuario, metodo: 'qr', recibido: 0 }), /todavía no está listo/);
  await PedidoService.cambiarEstado({ idPedido: id, estado: 'en_preparacion', rol: 'cocina' });
  await PedidoService.cambiarEstado({ idPedido: id, estado: 'listo', rol: 'cocina' });
  await falla(PagoService.cobrar({ idPedido: id, idUsuario: ctx.usuario, metodo: 'efectivo', recibido: 5 }), /menor al total/);
  assert.equal((await db.query('SELECT estado FROM pedido WHERE id_pedido = $1', [id])).rows[0].estado, 'listo');
  await PagoService.cobrar({ idPedido: id, idUsuario: ctx.usuario, metodo: 'tarjeta' });
});
