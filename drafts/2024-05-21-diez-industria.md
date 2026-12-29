---
title: Doce años en la industria
description: Algo de lo que he aprendido después de doce años en la industria
tags: software engineering, career development
include_plotly: false
---

Llevo alrededor de 12 años en la industria del desarrollo de software. Estas son
algunas lecciones que he aprendido y que me han cambiado la perspectiva sobre
lo que hacemos.

Sin más:

## Ir lento no es ir seguro

Esto aplica a muchas cosas, y es un poco relacionado a la aversión al
riesgo. Un ejemplo:

* La empresa A establece que solo se puede desplegar a producción una vez al
  mes.
* La empresa B establece que cada equipo elige cuando desplegar según como le
  convenga.

¿Cuál empresa está siendo mas cuidadosa en la práctica? Esto será obvio
para cualquier persona que haya estado en esta industria por algún tiempo pero
no lo era para mí: La empresa B va a encontrar errores más rápido. Al desplegar
con mayor frecuencia, menos errores se van a acumular y la retroalimentación
será mas rápida. Mientras mas pequeño sea un _release_ menor será la probabilidad de que
tenga un _bug_. Un _release_ que acumula muchos cambios por otra parte, puede
contener muchos _bugs_ en potencia, y a la hora de _"debuggear"_ algo, lo mejor
es tener un espacio reducido de búsqueda.

Esto también aplica a otras cosas como el acercamiento técnico a un problema.
Por ejemplo, una migración de datos con dos posibles acercamientos:

1. Una migración en un solo paso: produciendo los nuevos datos y migrando todos
   los consumidores de los datos en un solo paso.
2. Una migración en demanda incremental: empezamos a migrar datos desde el día
   cero, haciendo que los consumidores de los datos migren los datos al consultarlos.

La primera solución puede ser más segura en apariencia, porque no afecta a los
consumidores de los datos desde el principio. Estamos siendo cuidadosos
en un solo paso. Pero el costo es similar al del anterior ejemplo: todos los
problemas aparecen de un solo golpe. El acercamiento que nos permite sacar a la
luz problemas más rápidamente es el mejor: Si introducimos una migración
incremental y en demanda podemos detectar problemas mas rápidamente. Podemos
seleccionar grupos de consumidores que queremos migrar primero, y eso nos permite
detectar problemas poco a poco.

El punto general es que hay prácticas que tienen la apariencia de ser más
seguras, pero que reflejan una aversión al riesgo que acumula posibles problemas.

## ¡El trabajo son detalles técnicos!

Una frase que escuchaba en Colombia, y que seguro también pronuncié, era "eso
es un detalle técnico" para referirse a que cierto detalle no necesita
discutirse en tal reunión por que es un detalle de implementación. Y no sé si la
cosa es que en Colombia la gente se acostumbra a hablar mierda (o
[_"handwave"_](https://en.wikipedia.org/wiki/Hand-waving) en inglés) pero es
común escucharla.

Resulta que los detalles técnicos no son cosa menor. ¡Los "detalles técnicos"
son el trabajo! Resolver las consecuencias e implicaciones de esos detalles
es parte de lo que hacemos. Necesitamos implementar una nueva funcionalidad:
¿cuáles son las implicaciones? ¿Es técnicamente posible? ¿Tenemos que hacer
alguna migración de datos? ¿Estamos seguros de que esta funcionalidad no va a
romper alguna cosa en otra parte del sistema?

Es claro que para ciertos problemas no podemos determinar todos los detalles
técnicos de frente. Lo que queremos, en cambio, es detallar lo suficiente como
para saber que el camino es viable y no van a haber obstáculos que nos obliguen
a detenernos a mitad de camino. Significa hacer la "debida diligencia" para
ahorrarnos problemas.

Cuando he entrevistado ingenieros, en la entrevista de "diseño de sistemas", he
notado que es la parte en la que uno puede separar a la gente que habla mierda y
la gente que sabe que hay que detallar soluciones. Como entrevistador, uno puede
pedirle al entrevistado que detalle al máximo: no es suficiente un diagrama de
componentes de alto nivel. En cambio, que haga un bosquejo del API, que detalle
las estructuras de datos, que escriba algo de pseudocódigo, etc... Haciendo esto
el candidato se puede dar cuenta de que lo que propuso tiene o no sentido.
Y dependiendo de como reaccione, uno puede determinar si es el tipo de ingeniero
que se ha acostumbrado a atacar problemas técnicos de forma detallada o no.

Imaginen que, en una entrevista de estas, el candidato propone usar un producto
de terceros para resolver la totalidad del problema (esta sería la forma más grande de hacerle _handwave_ a un problema). Aparte del obvio _"vendor lock-in"_, ¿el candidato puede explicar en
detalle cuales serían las consecuencias? ¿el candidato está seguro que ese producto
resuelve el problema con las garantías y funcionalidades que necesitamos? ¿el
candidato sabe exactamente qué funcionalidades del producto (e.g. cuales APIs)
debemos usar y qué implicaría conectar nuestro sistema con ese producto?

En otras palabras: no le hagan _handwave_ a problemas técnicos,
[sean específicos](https://www.lesswrong.com/posts/NgtYDP3ZtLJaM248W/sotw-be-specific).

## Resolver problemas "simples" de la mejor forma

Algo que suelo escuchar de muchos ingenieros describiendo lo que hacen (sobre
todo ingenieros de _backend_) es que su trabajo apenas consiste en conectar APIs
, como disculpándose por el hecho de que su trabajo no tiene un resultado visual
como el de un ingeniero de _frontend_ o un ingeniero móvil. Creo que existe esta
idea de que "conectar APIs" es un trabajo simple y por lo tanto no tan valioso.

Una de las cosas que he descubierto es que incluso esos problemas tan sencillos
pueden ser oportunidades para mejorar y afinar el oficio de uno. Uno de los
proyectos en los que más aprendí fue desarrollando un sistema de autenticación.
Uno podría pensar, ¿donde está la complejidad en esto? Y en efecto sabíamos que
iba a ser simple, pero eso no evitó que el equipo decidiera poner la barra de
calidad lo más alto que pudiéramos, haciendo uso de las mejores prácticas que
conociéramos y siendo lo más exhaustivos en el _testeo_. Hicimos pruebas unitarias
exhaustivas, pruebas de integración, y pruebas
e2e sobre los ambientes desplegados (y terminamos aprendiendo en qué punto esto
era demasiado y en qué partes era necesario). Hicimos despliegues con _zero downtime_,
establecimos políticas de escalamiento y las probamos con pruebas de rendimiento,
etc...

El típico ejemplo de subestimar problemas es ese que produce sistemas con un
[modelo de dominio anémico](https://martinfowler.com/bliki/AnemicDomainModel.html).
Por ejemplo, desarrollar un CRUD cuando un API semánticamente significativo
habría sido lo adecuado.

Entonces, la próxima vez que les den un problema sencillo, pregúntate ¿Cuál es
la mejor forma de resolverlo? ¿Si es tan sencillo, estamos simplificándolo o
subestimando las complejidades? ¿Como podemos evitar el _boilerplate_
, el trabajo simplón y reemplazarlos por algo más inteligente?

## No descuidar el "oficio"

Al principio de la carrera de uno, ciertas decisiones como qué IDE vas a usar,
qué terminal, etc.. son lo primero en lo que pensamos para ser más productivos.

Cosas como:

* ¿Conoces atajos de teclado que te permiten ahorrar tiempo?
* ¿Usas `curl` o usas algo más elaborado como httpie?
* ¿Tienes automatizadas tareas recurrentes en tu trabajo con _scripts_?

Hacer este tipo de cosas de forma eficiente es importante cuando eres un contribuidor
individual dentro de tu equipo. Pero a medida que atacas problemas más grandes, te tienes que concentrar en otras
prioridades de mayor abstracción. Y al hacer eso, puedes terminar descuidando
esa parte del "oficio", que si bien no pensamos es importante, si nos puede
seguir ahorrando tiempo y haciéndonos más efectivos.

El punto es que no hay que descuidar esta
parte del trabajo y menospreciarla. Tener un flujo de trabajo eficiente te da mas
tiempo para trabajar en los problemas mas carnudos, y va a seguir ahorrándote tiempo
seas un _junior_ o un _engineering manager_.

## Tener la carne en el asador

Creo que nunca he trabajado en un sitio donde haya arquitectos puros. Es decir,
personas cuyo único trabajo es diseñar sistemas para que _otros_ los implementen.
Lo que he visto en cambio, es que si tu lo propones, tu lo implementas, mantienes
y operas (esto último ha cambiado un poco con las últimas tendencias de la
industria pero no voy a desviarme). Tal vez no en su totalidad, pero diseñar
algo usualmente ha implicado estar involucrado en su ejecución.

El punto es que la mejor forma de construir sistemas es alinear incentivos:
¿quieres que los sistemas de la empresa respondan bien ante fallas? entonces haz
que los que los diseñen sean los mismos que tengan que responder por esas fallas.
¿Quieres que tu sistema sea mantenible desde el comienzo? una vez más: los que
lo crean son los mismos que lo mantienen. Y un largo etc.. Esta actitud o
estrategia se llama tener carne en el asador, o en inglés ["skin in the game"](https://en.wikipedia.org/wiki/Skin_in_the_game_(phrase))

Este punto está muy relacionado con el anterior. ¿Quieres que un ingeniero sea
específico en su diseño de soluciones? Para obligarlo a ser específico recuérdale
que no es un simple ejercicio de diseño sino que ellos van a tener que implementarlo.

¿Saben por qué Bancolombia tiene una disponibilidad tan irregular? Probablemente
nadie en liderazgo de tecnología hace parte de la rotación de guardias.

## Conclusión: decisiones y consecuencias

Las anteriores lecciones comparten un tema: **reducir la distancia entre una
decisión y sus consecuencias**. Esto sigue siendo verdad, incluso cuando los detalles técnicos
pueden ser parcialmente delegados a una IA.

Empecé a escribir este post hace mas de dos años, cuando el desarrollo asistido
con IA apenas estaba empezando, pero creo que estos principios siguen importando.
Siguen siendo ciertos por que nuestro trabajo sigue implicando consecuencias de
decisiones técnicas, y seguimos siendo responsables por esas consecuencias. Esto,
sin importar que podamos ejecutar (y decidir) mas rápidamente gracias a la IA.

Estas lecciones acercan las decisiones con sus consecuencias, y hay dos formas
de hacer esto:

- *"Front-loading"*: Acercar la decisión con su consecuencia _en el tiempo_.
  Esto se logra cuando hacemos primeramente el trabajo que es arriesgado (e.g. no ir lento) o engorroso (tener un buen setup inicial) o riguroso (resolver esos problemas simples en detalle).
- Alinear incentivos: Acercar la decisión con su consecuencia _en las personas_.
  Para que la gente tome mejores decisiones, podemos hacerlos partícipes
  de las consecuencias de esas decisiones.

Así que, ante la próxima decisión que tengas que tomar, pregúntate: ¿qué
consecuencias estoy posponiendo? ¿Qué consecuencias puedo adelantar? ¿Tomaría la
misma decisión si las consecuencias me tocaran a mí?
