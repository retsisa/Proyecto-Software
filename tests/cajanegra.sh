#!/bin/bash
# Pruebas de caja negra por HTTP. Requiere el servidor en marcha y un administrador creado:
#   ADMIN_EMAIL=admin@resto.com ADMIN_PASS=Clave123 bash tests/cajanegra.sh [http://localhost:3000]
B=${1:-http://localhost:3000}; E=${ADMIN_EMAIL:-admin@resto.com}; P=${ADMIN_PASS:-Clave123}
D=$(mktemp -d); cd $D; OK=0; FAIL=0
code(){ curl -s -o out.html -w "%{http_code}" "$@"; }
loc(){ curl -s -i "$@" | grep -i '^location' | tr -d '\r' | python3 -c "import sys,urllib.parse as u;print(u.unquote(sys.stdin.read().strip()))"; }
chk(){ if [[ "$3" == *"$2"* ]]; then echo "OK    $1 -> $3"; OK=$((OK+1)); else echo "FALLA $1 -> esperado «$2», obtenido «$3»"; FAIL=$((FAIL+1)); fi; }
SUF=$RANDOM

chk "CN-01 login con contraseña incorrecta" 401 "$(code -d "email=$E&password=incorrecta" $B/login)"
chk "CN-02 login con correo inexistente" 401 "$(code -d "email=nadie@x.com&password=123456" $B/login)"
chk "CN-03 login de administrador correcto" 302 "$(code -c a.jar -d "email=$E&password=$P" $B/login)"
chk "CN-04 acceso al panel con sesión" 200 "$(code -b a.jar $B/dashboard)"
chk "CN-05 acceso al panel sin sesión redirige" 302 "$(code $B/dashboard)"
for r in "mesero:2" "cocina:3" "caja:4"; do n=${r%%:*}; i=${r##*:}
  chk "CN-06 crear usuario $n" "ok=Usuario creado" "$(loc -b a.jar -d "nombre=Prueba&apellido=$n&email=$n$SUF@resto.com&password=secreto1&idRol=$i" $B/usuarios)"
  code -c $n.jar -d "email=$n$SUF@resto.com&password=secreto1" $B/login >/dev/null
done
chk "CN-07 contraseña corta al crear usuario" "err=La contraseña debe tener" "$(loc -b a.jar -d "nombre=A&apellido=B&email=c$SUF@x.com&password=123&idRol=2" $B/usuarios)"
chk "CN-08 correo duplicado al crear usuario" "err=Ese valor ya existe" "$(loc -b a.jar -d "nombre=A&apellido=B&email=mesero$SUF@resto.com&password=secreto1&idRol=2" $B/usuarios)"
chk "CN-09 mesero no accede a /menu" 403 "$(code -b mesero.jar $B/menu)"
chk "CN-10 cocina no accede a /mesas" 403 "$(code -b cocina.jar $B/mesas)"
chk "CN-11 caja no accede a /reportes" 403 "$(code -b caja.jar $B/reportes)"
chk "CN-12 mesero no puede crear usuarios" 403 "$(code -b mesero.jar -d "nombre=X&apellido=Y&email=z$SUF@x.com&password=secreto1&idRol=1" $B/usuarios)"
chk "CN-13 crear plato válido" "ok=Plato agregado" "$(loc -b a.jar -d "nombre=Plato$SUF&idCategoria=3&precio=33.5" $B/menu/platos)"
chk "CN-13b crear plato para eliminar" "ok=Plato agregado" "$(loc -b a.jar -d "nombre=Temporal$SUF&idCategoria=3&precio=9" $B/menu/platos)"
chk "CN-14 crear plato con precio negativo" "err=El precio debe ser mayor a cero" "$(loc -b a.jar -d 'nombre=X&idCategoria=3&precio=-5' $B/menu/platos)"
chk "CN-15 crear plato sin nombre" "err=Escribe el nombre" "$(loc -b a.jar -d 'nombre=&idCategoria=3&precio=5' $B/menu/platos)"
chk "CN-16 crear mesa válida" "ok=Mesa" "$(loc -b a.jar -d "numero=$((1000+SUF))&capacidad=4" $B/mesas)"
chk "CN-17 crear mesa con número repetido" "err=Ese valor ya existe" "$(loc -b a.jar -d 'numero=1&capacidad=4' $B/mesas)"
chk "CN-18 crear mesa con capacidad 0" "err=Número y capacidad" "$(loc -b a.jar -d 'numero=77777&capacidad=0' $B/mesas)"
MESA=$(curl -s -b mesero.jar $B/mesas | grep -o 'pedidos/nuevo/[0-9]*' | head -1 | grep -o '[0-9]*$')
chk "CN-19 pantalla de nuevo pedido" 200 "$(code -b mesero.jar $B/pedidos/nuevo/$MESA)"
chk "CN-20 mesa inexistente en nuevo pedido" 404 "$(code -b mesero.jar $B/pedidos/nuevo/99999999)"
PL=$(curl -s -b mesero.jar $B/pedidos/nuevo/$MESA | grep -o 'data-id="[0-9]*"' | head -1 | grep -o '[0-9]*')
R=$(curl -s -b mesero.jar -H 'Content-Type: application/json' -d "{\"idMesa\":$MESA,\"items\":[{\"idPlato\":$PL,\"cantidad\":2,\"observacion\":\"sin cebolla\"}]}" $B/pedidos)
chk "CN-21 crear pedido válido" idPedido "$R"; PED=$(echo $R | grep -o '[0-9]*')
chk "CN-22 pedido sin platos" "Agrega al menos un plato" "$(curl -s -b mesero.jar -H 'Content-Type: application/json' -d "{\"idMesa\":$MESA,\"items\":[]}" $B/pedidos)"
chk "CN-23 pedido con cantidad negativa" "no válida" "$(curl -s -b mesero.jar -H 'Content-Type: application/json' -d "{\"idMesa\":$MESA,\"items\":[{\"idPlato\":$PL,\"cantidad\":-1}]}" $B/pedidos)"
chk "CN-24 pedido con plato inexistente" "ya no está disponible" "$(curl -s -b mesero.jar -H 'Content-Type: application/json' -d "{\"idMesa\":$MESA,\"items\":[{\"idPlato\":99999999,\"cantidad\":1}]}" $B/pedidos)"
chk "CN-25 pedido sin sesión" 302 "$(code -H 'Content-Type: application/json' -d '{}' $B/pedidos)"
chk "CN-26 la cocina ve el pedido nuevo" "Pedido #$PED" "$(curl -s -b cocina.jar $B/cocina | grep -o "Pedido #$PED" | head -1)"
chk "CN-27 la cocina recibe aviso de novedad" ultimo "$(curl -s -b cocina.jar $B/api/cocina/novedades)"
chk "CN-28 cocina empieza a preparar" "ok=Pedido actualizado" "$(loc -b cocina.jar -d 'estado=en_preparacion&volver=/cocina' $B/pedidos/$PED/estado)"
chk "CN-29 cocina no puede marcar entregado" "err=Tu rol no puede" "$(loc -b cocina.jar -d 'estado=entregado&volver=/cocina' $B/pedidos/$PED/estado)"
chk "CN-30 caja no cobra un pedido no listo" "err=El pedido todavía no está listo" "$(loc -b caja.jar -d "idPedido=$PED&metodo=qr&recibido=0" $B/pagos)"
chk "CN-31 cocina marca listo" "ok=Pedido actualizado" "$(loc -b cocina.jar -d 'estado=listo&volver=/cocina' $B/pedidos/$PED/estado)"
chk "CN-32 caja ve el pedido por cobrar" "Pedido #$PED" "$(curl -s -b caja.jar $B/cobro | grep -o "Pedido #$PED" | head -1)"
chk "CN-33 efectivo insuficiente" "err=El monto recibido es menor" "$(loc -b caja.jar -d "idPedido=$PED&metodo=efectivo&recibido=1" $B/pagos)"
chk "CN-34 método de pago inválido" "err=Método de pago no válido" "$(loc -b caja.jar -d "idPedido=$PED&metodo=bitcoin&recibido=1" $B/pagos)"
chk "CN-35 cobro en efectivo con cambio" "Cambio" "$(loc -b caja.jar -d "idPedido=$PED&metodo=efectivo&recibido=500" $B/pagos)"
chk "CN-36 comprobante del pedido pagado" 200 "$(code -b caja.jar $B/comprobante/$PED)"
chk "CN-37 no se cobra dos veces" "err=El pedido todavía no está listo" "$(loc -b caja.jar -d "idPedido=$PED&metodo=qr&recibido=0" $B/pagos)"
chk "CN-38 comprobante de pedido inexistente" 404 "$(code -b caja.jar $B/comprobante/99999999)"
chk "CN-39 reporte del día incluye la venta" "Bs" "$(curl -s -b a.jar $B/reportes | grep -o 'Ventas del periodo' | head -1; curl -s -b a.jar $B/reportes | grep -o 'Bs [0-9.]*' | head -1)"
chk "CN-40 reporte con fecha inválida no falla" 200 "$(code -b a.jar "$B/reportes?desde=abc&hasta=zzz")"
chk "CN-41 ruta inexistente" 404 "$(code -b a.jar $B/no-existe)"
chk "CN-42 cerrar sesión" 302 "$(code -b a.jar -X POST $B/logout)"
TMP=$(curl -s -b a.jar $B/menu | grep -B8 "Temporal$SUF" | grep -o 'platos/[0-9]*/eliminar' | head -1 | grep -o '[0-9]*')
chk "CN-43 eliminar un plato sin pedidos" "ok=Plato eliminado" "$(loc -b a.jar -X POST $B/menu/platos/$TMP/eliminar)"
chk "CN-44 eliminar un plato que ya está en pedidos" "err=No se puede eliminar" "$(loc -b a.jar -X POST $B/menu/platos/$PL/eliminar)"
chk "CN-45 eliminar un plato inexistente" "err=El plato no existe" "$(loc -b a.jar -X POST $B/menu/platos/99999999/eliminar)"
chk "CN-46 mesero no puede eliminar platos" 403 "$(code -b mesero.jar -X POST $B/menu/platos/$PL/eliminar)"
echo; echo "Resultado: $OK correctas, $FAIL fallidas, total $((OK+FAIL))"
