// A Plotly chart that was made for a wide screen cannot be read in the column
// of a phone: its margins and its legend leave the plot a third of the width,
// and the labels that are pinned to dates land on top of each other. While a
// chart of the page is narrow, it gets the layout below. When it is wide
// again, it gets its own layout back.
// templates/default.html loads this file together with Plotly.
(function () {
	const NARROW = 700; // px of chart width under which the narrow layout applies
	const TITLE_SIZE = 14; // px
	const TITLE_LINE = 18; // px
	const MARGIN = 8; // px

	// Plotly does not break a title that is wider than the chart: it cuts it.
	function wrapped(text, width) {
		const perLine = Math.floor((width - 2 * MARGIN) / (TITLE_SIZE * 0.6));
		return text.split(' ').reduce((lines, word) => {
			const last = lines[lines.length - 1];
			return last !== undefined && (last + ' ' + word).length <= perLine
				? [...lines.slice(0, -1), last + ' ' + word]
				: [...lines, word];
		}, []);
	}

	function narrowLayout(wide, width) {
		const narrow = structuredClone(wide);
		const title = typeof wide.title === 'string' ? { text: wide.title } : wide.title || {};
		const titleLines = wrapped(title.text || '', width);
		// The axes ask for the room that their labels need (automargin), so
		// the margins only keep the plot off the edges and under the title.
		narrow.margin = { l: MARGIN, r: MARGIN, t: 30 + TITLE_LINE * titleLines.length, b: MARGIN };
		narrow.title = {
			...title,
			text: titleLines.join('<br>'),
			font: { size: TITLE_SIZE },
			x: 0, xref: 'paper', xanchor: 'left',
			y: 1, yref: 'container', yanchor: 'top', pad: { t: 12 }
		};
		// Under the plot, not beside it
		narrow.legend = { ...wide.legend, orientation: 'h', x: 0, xanchor: 'left', y: -0.18, yanchor: 'top' };
		// A label pinned to a value of the x axis. At this width such labels
		// overlap, and the axis stretches its range to make room for their text.
		narrow.annotations = (wide.annotations || []).filter(annotation => annotation.xref !== 'x');
		Object.keys(narrow).filter(key => /^[xy]axis\d*$/.test(key)).forEach(key => {
			narrow[key] = { ...narrow[key], automargin: true };
		});
		return narrow;
	}

	function fit(chart) {
		const width = chart.element.clientWidth;
		// The narrow layout depends on the width. The wide one does not.
		const fitted = width < NARROW ? width : 'wide';
		if (fitted === chart.fitted) {
			return;
		}
		chart.fitted = fitted;
		// Plotly writes into the layout it is given, so each one gets a copy.
		Plotly.react(chart.element, chart.element.data,
			fitted === 'wide' ? structuredClone(chart.wide) : narrowLayout(chart.wide, width));
	}

	function init() {
		if (!window.Plotly) {
			return;
		}
		const charts = [...document.querySelectorAll('.plotly-graph-div')]
			.filter(element => element.layout)
			.map(element => ({ element, wide: structuredClone(element.layout), fitted: 'wide' }));
		const fitAll = () => charts.forEach(fit);
		fitAll();
		window.addEventListener('resize', fitAll);
	}

	if (document.readyState === 'loading') {
		document.addEventListener('DOMContentLoaded', init);
	} else {
		init();
	}
})();
