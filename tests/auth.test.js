const test = require('node:test');
const assert = require('node:assert/strict');
const jwt = require('jsonwebtoken');

process.env.JWT_SECRET = 'secreto-de-prueba';
const { autenticar, permitir } = require('../middleware/auth');

function respuesta() {
  const r = { redirigido: null, estado: null, cookieBorrada: false, locals: {} };
  r.redirect = (u) => { r.redirigido = u; };
  r.status = (s) => { r.estado = s; return r; };
  r.render = () => r;
  r.clearCookie = () => { r.cookieBorrada = true; };
  return r;
}

test('CB-08 autenticar sin cookie: redirige a /login', () => {
  const res = respuesta();
  autenticar({ cookies: {} }, res, () => assert.fail('no debe continuar'));
  assert.equal(res.redirigido, '/login');
});

test('CB-09 autenticar con token válido: continúa y guarda el usuario', () => {
  const token = jwt.sign({ id: 1, rol: 'mesero' }, process.env.JWT_SECRET);
  const req = { cookies: { token } };
  let siguio = false;
  autenticar(req, respuesta(), () => { siguio = true; });
  assert.ok(siguio);
  assert.equal(req.usuario.rol, 'mesero');
});

test('CB-10 autenticar con token firmado con otra clave: borra la cookie y redirige', () => {
  const token = jwt.sign({ id: 1, rol: 'administrador' }, 'otra-clave');
  const res = respuesta();
  autenticar({ cookies: { token } }, res, () => assert.fail('no debe continuar'));
  assert.equal(res.redirigido, '/login');
  assert.ok(res.cookieBorrada);
});

test('CB-11 autenticar con token expirado: redirige a /login', () => {
  const token = jwt.sign({ id: 1, rol: 'caja' }, process.env.JWT_SECRET, { expiresIn: -10 });
  const res = respuesta();
  autenticar({ cookies: { token } }, res, () => assert.fail('no debe continuar'));
  assert.equal(res.redirigido, '/login');
});

test('CB-12 permitir deja pasar a un rol autorizado', () => {
  let siguio = false;
  permitir('caja', 'administrador')({ usuario: { rol: 'caja' } }, respuesta(), () => { siguio = true; });
  assert.ok(siguio);
});

test('CB-13 permitir responde 403 a un rol no autorizado', () => {
  const res = respuesta();
  permitir('administrador')({ usuario: { rol: 'mesero' } }, res, () => assert.fail('no debe continuar'));
  assert.equal(res.estado, 403);
});
