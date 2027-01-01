// The script is loaded at the end of <body>, so the page is already parsed.
initNotes();
initTheme();
initMenu();

// Turn any <div class="gallery"> into a slideshow
initGalleries();

// Start the recordings of any <div class="race"> together
initRaces();

// Initialize responsive images
makeImagesResponsive();

// Scale down embeds that are wider than the text column
fitEmbedsToColumn();

// Show the card of a link while the pointer rests on it
initLinkPreviews();

// Load the comments of a post when the reader asks for them
initComments();

// Para mostrar y esconder las notas apartes:
function initNotes() {
	document.querySelectorAll('.note').forEach(note => {
		const content = note.querySelector('.note-content');
		const header = note.querySelector('.aside-header');
		if (!content || !header) {
			return;
		}
		// The stylesheet keeps a note closed until it has this class
		header.addEventListener('click', () => content.classList.toggle('is-open'));
	});
}

// Disqus brings the scripts of advertisers and of identity brokers with it. So
// a post loads its comments only when the reader asks for them, with the button
// or with a link to one comment.
function initComments() {
	const comments = document.querySelector('.comments');
	if (!comments) {
		return;
	}
	const button = comments.querySelector('.comments__load');
	const notice = comments.querySelector('.comments__notice');
	const load = () => {
		// The template gives the words, in the language of the post
		const { disqusUrl, disqusPath, loading, failed } = comments.dataset;
		// Disqus reads this global when its script starts
		window.disqus_config = function () {
			this.page.url = disqusUrl;
			// Disqus finds a thread by this identifier. The threads that exist
			// were made with identifiers of this form.
			this.page.identifier = disqusPath.replace('posts/', '').replace('.md', '');
		};
		button.disabled = true;
		button.textContent = loading;
		const script = document.createElement('script');
		script.src = 'https://miguel-vila.disqus.com/embed.js';
		script.setAttribute('data-timestamp', Date.now());
		script.addEventListener('load', () => comments.remove());
		script.addEventListener('error', () => {
			button.remove();
			notice.textContent = failed;
		});
		document.head.appendChild(script);
	};
	button.addEventListener('click', load, { once: true });
	if (location.hash.startsWith('#comment-')) {
		load();
	}
}

// The theme is already on <html>, set before the first paint by the inline
// script in templates/default.html. Here we only change it.
function initTheme() {
	const root = document.documentElement;
	const toggle = document.querySelector('.dark__mode > button');

	function show(dark) {
		root.classList.toggle('dark', dark);
		if (toggle) {
			toggle.setAttribute('aria-pressed', String(dark));
		}
	}
	show(root.classList.contains('dark'));

	if (toggle) {
		toggle.addEventListener('click', () => {
			const dark = !root.classList.contains('dark');
			show(dark);
			localStorage.setItem('theme', dark ? 'dark' : 'light');
		});
	}

	// Follow the OS while the reader has not chosen a theme here.
	window.matchMedia('(prefers-color-scheme: dark)').addEventListener('change', e => {
		if (!localStorage.getItem('theme')) {
			show(e.matches);
		}
	});
}

// On a phone the stylesheet makes the nav an overlay that covers the page.
// While it is open, it is all that a keyboard or a screen reader can reach.
// The stylesheet hides the closed overlay from both.
function initMenu() {
	const nav = document.getElementById('main-nav');
	const opener = document.querySelector('.menu__mobile > button');
	if (!nav || !opener) {
		return;
	}
	const closer = nav.querySelector('.close__menu');
	let open = false;

	function show(opened) {
		open = opened;
		nav.classList.toggle('is-open', open);
		opener.setAttribute('aria-expanded', String(open));
		// The page behind the overlay does not scroll
		document.documentElement.classList.toggle('has-open-menu', open);
		setInertOutside(nav, open);
		(open ? closer : opener).focus();
	}

	opener.addEventListener('click', () => show(true));
	closer.addEventListener('click', () => show(false));
	document.addEventListener('keydown', e => {
		if (open && e.key === 'Escape') {
			show(false);
		}
	});
	// A window that grows past the phone layout has no overlay left to close.
	window.addEventListener('resize', () => {
		if (open && getComputedStyle(nav).position !== 'fixed') {
			show(false);
		}
	});
}

// Take everything outside the element out of the reach of the keyboard and of
// assistive technology, or give it back.
function setInertOutside(element, inert) {
	for (let node = element; node !== document.body; node = node.parentElement) {
		for (const sibling of node.parentElement.children) {
			if (sibling !== node) {
				sibling.inert = inert;
			}
		}
	}
}

// A link that the build gave a card (`data-preview-*`, see LinkPreviews.hs)
// shows it at the pointer when the pointer rests on the link, and under the
// link when the keyboard reaches it. The card is a look ahead and nothing
// more: it takes no pointer events, and a click still follows the link.
// A device without a pointer that hovers gets no cards: there a tap is how a
// link is followed.
function initLinkPreviews() {
	if (!window.matchMedia('(hover: hover) and (pointer: fine)').matches) {
		return;
	}

	const REST = 350;  // ms on a link before its card shows, so that a pointer on its way elsewhere opens nothing
	const OFFSET = 16; // px between the pointer and the card
	const MARGIN = 8;  // px kept free at the edges of the window

	const card = document.createElement('div');
	card.className = 'link-preview';
	card.setAttribute('aria-hidden', 'true'); // the link names itself already
	const image = document.createElement('img');
	image.className = 'link-preview__image';
	image.alt = '';
	const title = document.createElement('div');
	title.className = 'link-preview__title';
	const description = document.createElement('div');
	description.className = 'link-preview__description';
	const site = document.createElement('div');
	site.className = 'link-preview__site';
	const text = document.createElement('div');
	text.className = 'link-preview__text';
	text.append(title, description, site);
	card.append(image, text);
	document.body.append(card);

	let link = null;    // the link the reader is on
	let resting = null; // the pending show
	let pointer = null; // where the pointer was last seen on the link

	const linkAt = target =>
		target instanceof Element ? target.closest('a[data-preview-title]') : null;

	function fill() {
		const data = link.dataset;
		title.textContent = data.previewTitle;
		description.textContent = data.previewDescription || '';
		description.hidden = !data.previewDescription;
		site.textContent = link.hostname.replace(/^www\./, '');
		image.hidden = !data.previewImage;
		if (data.previewImage) {
			const width = Number(data.previewImageWidth);
			const height = Number(data.previewImageHeight);
			// The size is set before the picture arrives, so the card
			// is placed once and does not jump.
			image.width = width;
			image.height = height;
			image.src = data.previewImage;
			card.classList.toggle('link-preview--upright', height > width);
		} else {
			image.removeAttribute('src');
			card.classList.remove('link-preview--upright');
		}
	}

	// Below and right of the point, or on the other side where the window ends.
	function place(x, y, clearance) {
		const width = card.offsetWidth;
		const height = card.offsetHeight;
		const view = document.documentElement;
		let left = x + OFFSET;
		if (left + width > view.clientWidth - MARGIN) {
			left = Math.max(MARGIN, x - OFFSET - width);
		}
		let top = y + clearance;
		if (top + height > view.clientHeight - MARGIN) {
			top = Math.max(MARGIN, y - clearance - height);
		}
		card.style.left = (left + window.scrollX) + 'px';
		card.style.top = (top + window.scrollY) + 'px';
	}

	function show(place_) {
		fill();
		card.classList.add('is-shown');
		place_();
	}

	function leave() {
		clearTimeout(resting);
		resting = null;
		link = null;
		card.classList.remove('is-shown');
	}

	const track = e => { pointer = { x: e.clientX, y: e.clientY }; };

	document.addEventListener('mouseover', e => {
		const entered = linkAt(e.target);
		if (!entered || entered === link) {
			return;
		}
		leave();
		link = entered;
		track(e);
		if (link.dataset.previewImage) {
			new Image().src = link.dataset.previewImage; // on its way while the pointer rests
		}
		resting = setTimeout(() => show(() => place(pointer.x, pointer.y, OFFSET)), REST);
	});
	document.addEventListener('mousemove', e => {
		if (link && !card.classList.contains('is-shown')) {
			track(e);
		}
	});
	document.addEventListener('mouseout', e => {
		if (link && linkAt(e.target) === link && !link.contains(e.relatedTarget)) {
			leave();
		}
	});

	document.addEventListener('focusin', e => {
		const reached = linkAt(e.target);
		if (!reached || !reached.matches(':focus-visible')) {
			return;
		}
		leave();
		link = reached;
		const box = link.getBoundingClientRect();
		show(() => place(box.left - OFFSET, box.bottom, MARGIN));
	});
	document.addEventListener('focusout', leave);

	document.addEventListener('keydown', e => {
		if (e.key === 'Escape') {
			leave();
		}
	});
	document.addEventListener('mousedown', leave);
	window.addEventListener('scroll', leave, { passive: true });
}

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
	const button = (className, label, text) => {
		const element = document.createElement('button');
		element.type = 'button';
		element.className = className;
		element.setAttribute('aria-label', label);
		element.textContent = text;
		return element;
	};

	document.querySelectorAll('.gallery').forEach(gallery => {
		// Find images at any depth: Pandoc wraps raw <img> tags in a <p>,
		// so they're usually not direct children of .gallery.
		const images = [...gallery.querySelectorAll('img')];
		if (images.length < 2) {
			return; // nothing to cycle through
		}

		// Mark images (so makeImagesResponsive skips them), then move each
		// slide into a slides container and drop any leftover wrappers
		// (e.g. Pandoc's <p>). A slide is the <a> that links the image when
		// the author wrapped it in one, so clicking a slide opens the full
		// image; otherwise it's the bare <img>.
		const slides = document.createElement('div');
		slides.className = 'gallery__slides';
		images.forEach(image => {
			image.classList.add('gallery__slide');
			const link = image.closest('a');
			slides.append(link && gallery.contains(link) ? link : image);
		});

		// The box of the slides takes the proportions of the tallest image.
		// The build writes the size of each image, so they are known before
		// the images arrive.
		const ratios = images.map(image =>
			Number(image.getAttribute('width')) / Number(image.getAttribute('height')));
		if (ratios.every(ratio => Number.isFinite(ratio) && ratio > 0)) {
			slides.style.setProperty('--gallery-ratio', Math.min(...ratios));
		}

		// Build the bottom controls: Prev | dots | Next
		const prev = button('gallery__btn gallery__prev', 'Previous image', '‹');
		const next = button('gallery__btn gallery__next', 'Next image', '›');
		const dotButtons = images.map((_, i) => button('gallery__dot', 'Go to image ' + (i + 1), ''));
		const dots = document.createElement('div');
		dots.className = 'gallery__dots';
		dots.append(...dotButtons);
		const controls = document.createElement('div');
		controls.className = 'gallery__controls';
		controls.append(prev, dots, next);

		gallery.replaceChildren(slides, controls);
		gallery.classList.add('is-ready');

		let current = 0;

		function show(index) {
			current = (index + images.length) % images.length; // wrap around
			images.forEach((image, i) => image.classList.toggle('is-active', i === current));
			dotButtons.forEach((dot, i) => dot.classList.toggle('is-active', i === current));
		}

		prev.addEventListener('click', () => show(current - 1));
		next.addEventListener('click', () => show(current + 1));
		dotButtons.forEach((dot, i) => dot.addEventListener('click', () => show(i)));

		// Swipe support for touch devices, in addition to the arrow buttons.
		let touchStartX = 0;
		let touchStartY = 0;
		let swiping = false;
		const SWIPE_THRESHOLD = 40; // px of horizontal travel to change slide

		slides.addEventListener('touchstart', e => {
			const touch = e.touches[0];
			touchStartX = touch.clientX;
			touchStartY = touch.clientY;
			swiping = false;
		}, { passive: true });

		// Not passive: a swipe has to stop the page from scrolling.
		slides.addEventListener('touchmove', e => {
			const touch = e.touches[0];
			const dx = touch.clientX - touchStartX;
			const dy = touch.clientY - touchStartY;
			// Once the gesture is clearly horizontal, treat it as a swipe:
			// flag it (so the tap-to-open link doesn't fire) and stop the
			// page from scrolling sideways. Vertical drags still scroll.
			if (Math.abs(dx) > Math.abs(dy) && Math.abs(dx) > 10) {
				swiping = true;
				e.preventDefault();
			}
		}, { passive: false });

		slides.addEventListener('touchend', e => {
			if (!swiping) {
				return; // a plain tap: let the link open the image
			}
			const dx = e.changedTouches[0].clientX - touchStartX;
			if (Math.abs(dx) > SWIPE_THRESHOLD) {
				show(dx < 0 ? current + 1 : current - 1); // left = next, right = prev
			}
		});

		// Suppress the click the browser fires after a swipe so it doesn't
		// navigate to the linked image.
		slides.addEventListener('click', e => {
			if (swiping) {
				e.preventDefault();
			}
		});

		show(0);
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
