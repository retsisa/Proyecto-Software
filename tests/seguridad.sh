#!/bin/bash
# Pruebas de seguridad por HTTP. Requiere el servidor en marcha:
#   ADMIN_EMAIL=admin@resto.com ADMIN_PASS=Clave123 bash tests/seguridad.sh [http://localhost:3000]
B=${1:-http://localhost:3000}; E=${ADMIN_EMAIL:-admin@resto.com}; P=${ADMIN_PASS:-Clave123}
D=$(mktemp -d); cd $D
code(){ curl -s -o out.html -w "%{http_code}" "$@"; }
loc(){ curl -s -i "$@" | grep -i '^location' | tr -d '\r'; }
r(){ echo "$1 | $2 | $3"; }
code -c a.jar -d "email=$E&password=$P" $B/login >/dev/null
TOKEN=$(grep token a.jar | awk '{print $7}')

r "SG-01 SQLi en login (' OR '1'='1)" "esperado 401" "$(code --data-urlencode "email=' OR '1'='1" --data-urlencode "password=' OR '1'='1" $B/login)"
r "SG-02 SQLi en login (correo válido + comentario --)" "esperado 401" "$(code --data-urlencode "email=$E'--" -d "password=x" $B/login)"
r "SG-03 SQLi en login (UNION SELECT)" "esperado 401" "$(code --data-urlencode "email=x' UNION SELECT 1,'a','b','c',1--" -d "password=x" $B/login)"
r "SG-04 SQLi en fechas del reporte" "esperado 200 y sin error" "$(code -b a.jar "$B/reportes?desde=2026-01-01';DROP%20TABLE%20pago;--&hasta=2026-12-31")"
r "SG-05 la tabla pago sigue existiendo tras SG-04" "esperado fila" "$(curl -s -b a.jar $B/reportes | grep -c 'Ventas del periodo')"
r "SG-06 SQLi en id de ruta (/pedidos/1;DROP.../estado)" "esperado sin 500" "$(code -b a.jar -d 'estado=listo' "$B/pedidos/1;DROP%20TABLE%20pedido/estado")"
r "SG-07 SQLi en JSON de pedido (idPlato como texto SQL)" "esperado 400" "$(code -b a.jar -H 'Content-Type: application/json' -d '{"idMesa":1,"items":[{"idPlato":"1 OR 1=1","cantidad":1}]}' $B/pedidos)"
r "SG-08 SQLi en nombre de plato (se guarda como texto)" "esperado ok=Plato agregado" "$(loc -b a.jar --data-urlencode "nombre=x'); DROP TABLE plato;--" -d 'idCategoria=1&precio=5' $B/menu/platos)"
curl -s -b a.jar $B/menu -o menu.html
r "SG-09 el texto SQL aparece escapado como dato, no ejecutado" "esperado >=1" "$(grep -c "DROP TABLE plato" menu.html)"

r "SG-10 XSS almacenado: <script> en nombre de plato" "esperado ok" "$(loc -b a.jar --data-urlencode 'nombre=<script>alert(1)</script>' -d 'idCategoria=1&precio=5' $B/menu/platos)"
curl -s -b a.jar $B/menu -o menu.html
r "SG-11 etiqueta <script> no aparece sin escapar en /menu" "esperado 0" "$(grep -c '<script>alert(1)</script>' menu.html)"
r "SG-12 la etiqueta aparece escapada (&lt;script&gt;)" "esperado >=1" "$(grep -c '&lt;script&gt;' menu.html)"
r "SG-13 XSS en mensaje de la URL (?err=<img onerror>)" "esperado 0 sin escapar" "$(curl -s -b a.jar "$B/dashboard?err=%3Cimg%20src=x%20onerror=alert(1)%3E" | grep -c '<img src=x onerror')"

r "SG-14 acceso sin cookie a /usuarios" "esperado 302" "$(code $B/usuarios)"
r "SG-15 token manipulado (firma alterada)" "esperado 302" "$(code -H "Cookie: token=${TOKEN}x" $B/usuarios)"
FORJADO=$(node -e "const j=require('$OLDPWD/node_modules/jsonwebtoken');console.log(j.sign({id:1,rol:'administrador'},'otra-clave'))" 2>/dev/null)
r "SG-16 token firmado con clave ajena (rol administrador)" "esperado 302" "$(code -H "Cookie: token=$FORJADO" $B/usuarios)"
NONE=$(node -e "const b=o=>Buffer.from(JSON.stringify(o)).toString('base64url');console.log(b({alg:'none',typ:'JWT'})+'.'+b({id:1,rol:'administrador'})+'.')")
r "SG-17 token con algoritmo none" "esperado 302" "$(code -H "Cookie: token=$NONE" $B/usuarios)"
r "SG-18 cierre de sesión borra la cookie" "esperado token= vacío" "$(curl -s -i -b a.jar -X POST $B/logout | grep -i 'set-cookie' | cut -c1-60)"
r "SG-19 atributos de la cookie de sesión" "HttpOnly y SameSite=Lax" "$(curl -s -i -d "email=$E&password=$P" $B/login | grep -i 'set-cookie' | sed 's/token=[^;]*/token=…/' | tr -d '\r')"
r "SG-21 recorrido de directorios (/..%2f..%2f.env)" "302 a /login o 404, sin contenido" "$(code --path-as-is "$B/..%2f..%2f.env")"
r "SG-22 acceso directo a .env por la ruta estática" "302 a /login o 404, sin contenido" "$(code $B/.env)"
r "SG-23 acceso al código fuente por la ruta estática" "302 a /login o 404, sin contenido" "$(code $B/app.js)"
r "SG-24 página de error no revela la traza" "esperado 0" "$(curl -s -b a.jar $B/pedidos/nuevo/abc | grep -ci 'at .*node_modules\|stack')"
r "SG-25 cabecera X-Powered-By" "hallazgo si aparece" "$(curl -s -I $B/login | grep -i 'x-powered-by' | tr -d '\r')"
r "SG-26 cabecera X-Frame-Options / CSP / HSTS" "hallazgo si faltan" "$(curl -s -I $B/login | grep -ciE 'x-frame-options|content-security-policy|strict-transport')"
echo "SG-27 intentos de fuerza bruta: 30 contraseñas incorrectas seguidas"
for i in $(seq 1 30); do code -d "email=$E&password=mala$i" $B/login; echo -n " "; done; echo
r "SG-28 login correcto tras 30 fallos (¿hay bloqueo?)" "200/302 = sin bloqueo" "$(code -d "email=$E&password=$P" $B/login)"
