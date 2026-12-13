const test = require('node:test');
const assert = require('node:assert/strict');
const { crearPago, metodosDisponibles } = require('../factories/pagoFactory');
const { ErrorNegocio } = require('../utils/errores');

test('CB-01 efectivo con monto exacto: cambio 0', () => {
  const p = crearPago('efectivo', 78, 78);
  assert.deepEqual([p.metodo, p.monto, p.cambio], ['efectivo', 78, 0]);
});

test('CB-02 efectivo con billete mayor: calcula el cambio', () => {
  assert.equal(crearPago('efectivo', 78, 100).cambio, 22);
});

test('CB-03 efectivo insuficiente: lanza ErrorNegocio', () => {
  assert.throws(() => crearPago('efectivo', 78, 10), ErrorNegocio);
});

test('CB-04 efectivo con monto recibido no numérico (NaN): lanza ErrorNegocio', () => {
  assert.throws(() => crearPago('efectivo', 78, NaN), ErrorNegocio);
});

test('CB-05 tarjeta y QR: cobran el total sin cambio', () => {
  assert.equal(crearPago('tarjeta', 50).cambio, 0);
  assert.equal(crearPago('qr', 50).monto, 50);
});

test('CB-06 método desconocido: lanza ErrorNegocio', () => {
  assert.throws(() => crearPago('cheque', 50, 50), /Método de pago no válido/);
});

test('CB-07 los métodos disponibles son efectivo, tarjeta y qr', () => {
  assert.deepEqual(metodosDisponibles.sort(), ['efectivo', 'qr', 'tarjeta']);
});
