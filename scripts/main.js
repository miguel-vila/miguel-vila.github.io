// Para mostrar y esconder las notas apartes:
$('.note .note-content').toggleClass('hide');

$('.note .aside-header').click(function (ev) {
	var noteContentElement = $(ev.target.parentElement.parentElement).find('.note-content');
	noteContentElement.toggleClass('hide');
});

$(document).ready(function () {
	// The theme is already on <html>, set before the first paint by the inline
	// script in templates/default.html. Here we only change it.
	$('.dark__mode>a').on("click", function (e) {
		e.preventDefault();
		const dark = !$("html").hasClass("dark");
		$("html").toggleClass("dark", dark);
		localStorage.setItem('theme', dark ? 'dark' : 'light');
	});

	// Follow the OS while the reader has not chosen a theme here.
	window.matchMedia('(prefers-color-scheme: dark)').addEventListener('change', function (e) {
		if (!localStorage.getItem('theme')) {
			$("html").toggleClass("dark", e.matches);
		}
	});

	$(".menu__mobile>a").on("click", function (e) {
		e.preventDefault();
		$('.bottom__header > nav').css("top", "0px");
		$('body,html').css("overflow-y", "hidden");
	});
	$('.close__menu').on("click", function (e) {
		e.preventDefault();
		$('.bottom__header > nav').css("top", "-100%");
		$('body,html').css("overflow-y", "initial");
	});
	
	// Turn any <div class="gallery"> into a slideshow
	initGalleries();

	// Start the recordings of any <div class="race"> together
	initRaces();

	// Initialize responsive images
	makeImagesResponsive();

	// Scale down embeds that are wider than the text column
	fitEmbedsToColumn();
});

// An embed with a width of its own, such as the Elm app in the Game of Life
// post, is wider than the text column on a phone. `zoom` shrinks the embed's
// box together with its contents, so the whole embed stays visible, keeps its
// proportions, leaves no empty space behind and still answers clicks at the
// place the reader touched.
function fitEmbedsToColumn() {
	document.querySelectorAll('.embed__fit').forEach(embed => {
		embed.style.zoom = ''; // measure the embed at its natural size
		const natural = embed.scrollWidth;
		const available = embed.clientWidth;
		if (natural > available && natural > 0) {
			embed.style.zoom = available / natural;
		}
	});
}

// A race: recordings of the same task that start at the same moment, so the
// reader sees how much sooner one of them is done.
// Author writes:  <div class="race"> <img src="a.gif" data-label="By hand"
// data-finish="30.7"> <img ...> </div>   (the build turns each GIF into a video)
// `data-finish` is the second at which the task is done in that recording;
// without it, the end of the video. Each video gets its label and a clock that
// stops at its finish. A video that ends keeps its last frame until the longest
// one ends, and then all of them start again. The race runs while it is on
// screen, and a click or tap pauses and resumes it.
// Without this script the videos loop on their own, as they do anywhere else.
function initRaces() {
	const RESTART_PAUSE = 2500; // ms that the final frames stay before a new run

	document.querySelectorAll('.race').forEach(race => {
		// Find videos at any depth: Pandoc wraps raw tags in a <p>.
		const videos = [...race.querySelectorAll('video')];
		if (videos.length < 2) {
			return; // nothing to race against
		}

		const lanes = videos.map(video => {
			video.loop = false;
			video.autoplay = false;
			video.controls = false;
			video.pause();

			const label = document.createElement('span');
			label.className = 'race__label';
			label.textContent = video.dataset.label || '';
			const clock = document.createElement('span');
			clock.className = 'race__clock';
			const element = document.createElement('div');
			element.className = 'race__lane';
			element.append(video, label, clock);
			return { element, video, clock, finish: Number(video.dataset.finish) || null };
		});
		race.replaceChildren(...lanes.map(lane => lane.element));

		let frame = null;   // the pending clock update
		let restart = null; // the pending new run
		let started = false;
		let pausedByReader = false;

		function showClocks() {
			lanes.forEach(lane => {
				const finish = lane.finish || lane.video.duration || 0;
				const done = finish > 0 && (lane.video.ended || lane.video.currentTime >= finish);
				lane.clock.textContent = (done ? finish : lane.video.currentTime).toFixed(1) + ' s';
				lane.element.classList.toggle('is-done', done);
			});
		}

		function tick() {
			showClocks();
			if (lanes.every(lane => lane.video.ended)) {
				frame = null;
				restart = setTimeout(run, RESTART_PAUSE);
				return;
			}
			frame = requestAnimationFrame(tick);
		}

		function halt() {
			cancelAnimationFrame(frame);
			clearTimeout(restart);
			frame = null;
			restart = null;
			lanes.forEach(lane => lane.video.pause());
		}

		// Plays the videos that have not ended: play() on one that has ended
		// would start it again on its own. A browser that refuses to play
		// without a gesture (iOS in Low Power Mode) leaves the race waiting
		// for a tap.
		function resume() {
			halt();
			const running = lanes.filter(lane => !lane.video.ended).map(lane => lane.video.play());
			Promise.all(running).then(
				() => { race.classList.remove('is-waiting'); tick(); },
				() => { halt(); race.classList.add('is-waiting'); }
			);
		}

		function run() {
			started = true;
			lanes.forEach(lane => { lane.video.currentTime = 0; });
			resume();
		}

		race.addEventListener('click', () => {
			if (race.classList.contains('is-waiting')) {
				pausedByReader = false;
				run();
			} else if (pausedByReader || lanes.every(lane => lane.video.ended)) {
				pausedByReader = false;
				resume();
			} else {
				pausedByReader = true;
				halt();
			}
		});

		new IntersectionObserver(entries => {
			if (!entries[entries.length - 1].isIntersecting) {
				halt();
			} else if (!pausedByReader) {
				// The first run starts every video from zero: the browser may
				// have played some of one before this script paused it.
				started && !lanes.every(lane => lane.video.ended) ? resume() : run();
			}
		}, { threshold: 0.5 }).observe(race);

		showClocks();
	});
}

// Progressive-enhancement image gallery / slideshow.
// Author writes:  <div class="gallery"> <img ...> <img ...> </div>
// This wraps the images in a slides container and adds Prev/Next + dot controls.
function initGalleries() {
	$('.gallery').each(function () {
		const $gallery = $(this);
		if ($gallery.data('gallery-init')) {
			return; // already enhanced
		}
		$gallery.data('gallery-init', true);

		// Find images at any depth: Pandoc wraps raw <img> tags in a <p>,
		// so they're usually not direct children of .gallery.
		const $images = $gallery.find('img');
		if ($images.length < 2) {
			return; // nothing to cycle through
		}

		// Mark images (so makeImagesResponsive skips them), then move each
		// slide into a slides container and drop any leftover wrappers
		// (e.g. Pandoc's <p>). A slide is the <a> that links the image when
		// the author wrapped it in one, so clicking a slide opens the full
		// image; otherwise it's the bare <img>.
		$images.addClass('gallery__slide');
		const $slides = $('<div class="gallery__slides"></div>');
		$images.each(function () {
			const $img = $(this);
			const $link = $img.closest('a');
			const $slide = ($link.length && $gallery.has($link).length) ? $link : $img;
			$slide.appendTo($slides);
		});
		$gallery.empty().append($slides);

		// Build the bottom controls: Prev | dots | Next
		const $prev = $('<button type="button" class="gallery__btn gallery__prev" aria-label="Previous image">‹</button>');
		const $next = $('<button type="button" class="gallery__btn gallery__next" aria-label="Next image">›</button>');
		const $dots = $('<div class="gallery__dots"></div>');
		$images.each(function (i) {
			$('<button type="button" class="gallery__dot" aria-label="Go to image ' + (i + 1) + '"></button>').appendTo($dots);
		});

		const $controls = $('<div class="gallery__controls"></div>');
		$controls.append($prev, $dots, $next);
		$gallery.append($controls);

		const $dotButtons = $dots.children();
		let current = 0;

		function show(index) {
			current = (index + $images.length) % $images.length; // wrap around
			$images.removeClass('is-active').eq(current).addClass('is-active');
			$dotButtons.removeClass('is-active').eq(current).addClass('is-active');
		}

		$prev.on('click', function () { show(current - 1); });
		$next.on('click', function () { show(current + 1); });
		$dotButtons.on('click', function () { show($(this).index()); });

		// Swipe support for touch devices, in addition to the arrow buttons.
		let touchStartX = 0;
		let touchStartY = 0;
		let swiping = false;
		const SWIPE_THRESHOLD = 40; // px of horizontal travel to change slide

		$slides.on('touchstart', function (e) {
			const touch = e.originalEvent.touches[0];
			touchStartX = touch.clientX;
			touchStartY = touch.clientY;
			swiping = false;
		});

		$slides.on('touchmove', function (e) {
			const touch = e.originalEvent.touches[0];
			const dx = touch.clientX - touchStartX;
			const dy = touch.clientY - touchStartY;
			// Once the gesture is clearly horizontal, treat it as a swipe:
			// flag it (so the tap-to-open link doesn't fire) and stop the
			// page from scrolling sideways. Vertical drags still scroll.
			if (Math.abs(dx) > Math.abs(dy) && Math.abs(dx) > 10) {
				swiping = true;
				e.preventDefault();
			}
		});

		$slides.on('touchend', function (e) {
			if (!swiping) {
				return; // a plain tap: let the link open the image
			}
			const dx = e.originalEvent.changedTouches[0].clientX - touchStartX;
			if (Math.abs(dx) > SWIPE_THRESHOLD) {
				show(dx < 0 ? current + 1 : current - 1); // left = next, right = prev
			}
		});

		// Suppress the click the browser fires after a swipe so it doesn't
		// navigate to the linked image.
		$slides.on('click', function (e) {
			if (swiping) {
				e.preventDefault();
			}
		});

		show(0);
	});
}

if ($(".post-meta").length) {
	let post = 0;
	$('.post-meta').each(function (index, elem) {
		if (post == 0) {
			if ($(elem).text().length > 7) {
				post = 1;
				$(".post-meta").css("min-width", "105px");
			} else {
				$(".post-meta").css("min-width", "65px");
			}
		}
	});
}

// Helper function to make images responsive
function makeImagesResponsive() {
	// Process all images in the main container
	const contentImages = document.querySelectorAll('.main__container img:not(.responsive-image):not(.gallery__slide)');
	contentImages.forEach(img => {
		// Skip images that are already processed or are icons/logos
		if (img.width < 50 || img.height < 50 || img.classList.contains('responsive-image')) {
			return;
		}
		
		// Add responsive class
		img.classList.add('responsive-image');
		
		// If the image has a parent that's a link, we need to style differently
		if (img.parentElement.tagName === 'A') {
			img.parentElement.style.display = 'inline-block';
			img.parentElement.style.maxWidth = '100%';
		}
		
		// Handle book covers specifically
		if (img.classList.contains('book-cover')) {
			// Make sure book covers have proper styling
			img.style.borderRadius = '4px';
		}
	});
	
	// Ensure image articles are properly laid out
	const imageArticles = document.querySelectorAll('.image__article');
	imageArticles.forEach(container => {
		// Check if we're on mobile
		if (window.innerWidth <= 640) {
			// Center the image container on mobile
			container.style.margin = '0 auto 20px auto';
		}
	});
}

// Run on page load and after any AJAX content loads
document.addEventListener('DOMContentLoaded', makeImagesResponsive);
window.addEventListener('load', makeImagesResponsive);
// Also run when window is resized to handle orientation changes
window.addEventListener('resize', makeImagesResponsive);
window.addEventListener('resize', fitEmbedsToColumn);
