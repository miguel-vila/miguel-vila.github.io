---
title: Mi primera semana en Recurse Center
description: Cómo me fue en mi primera semana en Recurse Center
source_fingerprint: 251e4650378ee23b35f720363e6260695241177e9149e7e8673ead93a5cf4494
---

<p class="image__article">
<img src="/images/rc-w1.jpeg" style="float: right; padding: 0.5em; width: 35%">
</p>

Acaba de terminar mi primera semana en [Recurse Center (RC)](https://www.recurse.com/) y hasta ahora ha sido muy chévere. Si no saben qué es RC, la descripción corta es "un retiro para programadores". Si eso no es suficiente pueden ir a su sitio web.

Empiezo mi batch de RC con dos objetivos: aprender sobre sistemas operativos (una materia de la universidad que no vi) y aprender sobre sistemas distribuidos. Para el primer objetivo estaba pensando en seguir [estas](http://www.rust-class.org/) clases y para el segundo estaba pensando que podría intentar implementar el [algoritmo de consenso Raft](https://raft.github.io/). No sé si voy a seguir con estos objetivos en las semanas que vienen. Todo el mundo está haciendo cosas chéveres y es fácil distraerse.

Ahora mismo [Spencer Russell](http://ssfrr.com/) está pasando un tiempo como residente en RC. Le dije que quería aprender algo de concurrencia en C, que es un área en la que él tiene algo de experiencia. Lo primero que hice fue implementar una cola thread-safe muy simple. Después decidí expandir el proyecto para implementar una pequeña librería de actores encima de eso. Programé en pareja con Spencer para hacerlo y [esto](https://github.com/miguel-vila/silly-actors/tree/8e36160c87b9e6f719b7ac75a08e54c6d9a6e2d4) es lo que tengo por el momento. Hasta ahora he aprendido mucho de Spencer: algunas cosas son muy específicas de C y otras son sobre concurrencia, diseño y manejo de memoria. Me di cuenta de que sería mejor aprender algunas de las cosas de C leyendo algún libro y [este](http://c.learncodethehardway.org/book/) se ve bueno (Nota: justo durante el fin de semana, antes de publicar este post, el libro dejó de estar disponible gratis en línea).

Ahora mismo tengo un bug en un ejemplo que escribí para la pequeña librería de actores y estoy tratando de encontrar la causa. Primero usé el viejo y confiable `printf` pero parece que usar `gdb` es mejor idea (algunas de estas cosas simples se me escapan). Gracias a otro recurser aprendí a hacer algunas cosas básicas con él y creo que es un buen punto de partida para encontrar la causa del bug.

Además de mis aventuras bobas con C estoy intentando aprender Rust. Hasta ahora lo más difícil que he encontrado es el sistema de ownership, que es una característica del sistema de tipos de Rust. Creo que la idea es prevenir accesos incorrectos a memoria (¿adiós a los segfaults?) y tal vez también hacerlo más seguro para concurrencia (¿evitar compartir la misma posición de memoria entre distintos hilos?).

También terminé de leer muy rápido el artículo de [Raft](https://raft.github.io/) y tengo una idea muy general del algoritmo. La próxima semana me gustaría intentar leerlo otra vez mientras esbozo una posible implementación.
