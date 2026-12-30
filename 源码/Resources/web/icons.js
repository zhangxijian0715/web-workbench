// 文件类型图标。图形素材取自设计源码，这里只保留图形数据，渲染逻辑独立实现。
(function () {
  const COLORS = {
    html: "#e8653a", code: "#d8a928", script: "#3178c6", vue: "#42b883", json: "#58a657",
    style: "#4f7bd8", scss: "#c6538c", python: "#3776ab", shell: "#5b8a4a", markdown: "#6b7280",
    xml: "#d8893a", yaml: "#c95c5c", sql: "#d4a017", pdf: "#e0453a", image: "#e0599b",
    video: "#f0652f", audio: "#8b5cf6", archive: "#c08428", sheet: "#2f9e57", slide: "#d64545",
    font: "#6366f1", text: "#94a3b8", config: "#7c8794", binary: "#9aa3ad"
  };

  const GLYPHS = {
    code: '<path class="glyph" d="M13.4 15.6 11 18l2.4 2.4M18.6 15.6 21 18l-2.4 2.4"/>',
    json: '<path class="glyph" d="M14.3 14.8c-.9 0-1.4.5-1.4 1.4v.8c0 .7-.35 1.1-1 1.25.65.15 1 .55 1 1.25v.8c0 .9.5 1.4 1.4 1.4"/><path class="glyph" d="M17.7 14.8c.9 0 1.4.5 1.4 1.4v.8c0 .7.35 1.1 1 1.25-.65.15-1 .55-1 1.25v.8c0 .9-.5 1.4-1.4 1.4"/>',
    shell: '<path class="glyph" d="M12.8 15.8 15 18l-2.2 2.2M17 20.6h3"/>',
    markdown: '<path class="glyph" d="M12 20.4v-5l2.5 2.4L17 15.4v5"/>',
    image: '<circle class="fill" cx="13.3" cy="15.4" r="1.25"/><path class="glyph" d="M11.4 21.4l2.9-3 2.1 2.1 1.5-1.6 2.3 2.5"/>',
    video: '<path class="fill" d="M14.2 15.3l5.2 2.7-5.2 2.7z"/>',
    audio: '<ellipse class="fill" cx="13" cy="21.2" rx="1.9" ry="1.45" transform="rotate(-18 13 21.2)"/><ellipse class="fill" cx="18.2" cy="19.8" rx="1.9" ry="1.45" transform="rotate(-18 18.2 19.8)"/><path class="glyph" d="M14.7 20.9V14.7M19.9 19.5V13.5"/><path class="glyph" style="stroke-width:2.3" d="M14.7 14.7 19.9 13.5"/>',
    archive: '<path class="glyph" d="M11.8 15.3h8.4"/><rect class="glyph" x="12" y="16.3" width="8" height="5.3" rx="1"/>',
    sheet: '<path class="glyph" d="M12 15.2h8v6.4h-8z"/><path class="glyph" d="M14.7 15.2v6.4M17.3 15.2v6.4M12 17.3h8M12 19.5h8"/>',
    slide: '<rect class="glyph" x="12" y="14.8" width="8" height="5.4" rx="1"/><path class="glyph" d="M16 20.2v1.5M14.4 21.7h3.2"/>',
    pdf: '<text x="16" y="20.6" text-anchor="middle" font-size="5.4" font-weight="700" fill="#fff" font-family="sans-serif">PDF</text>',
    font: '<path class="glyph" d="M13.1 21l2.9-6.4 2.9 6.4M14.2 18.7h3.6"/>',
    lines: '<path class="glyph" d="M12.5 15.6h7M12.5 18h7M12.5 20.4h4.4"/>'
  };

  const KIND_STYLE = {
    html: { color: COLORS.html, glyph: "code" },
    code: { color: COLORS.code, glyph: "code" },
    style: { color: COLORS.style, glyph: "lines" },
    json: { color: COLORS.json, glyph: "json" },
    markdown: { color: COLORS.markdown, glyph: "markdown" },
    text: { color: COLORS.text, glyph: "lines" },
    config: { color: COLORS.config, glyph: "lines" },
    image: { color: COLORS.image, glyph: "image" },
    video: { color: COLORS.video, glyph: "video" },
    audio: { color: COLORS.audio, glyph: "audio" },
    archive: { color: COLORS.archive, glyph: "archive" },
    pdf: { color: COLORS.pdf, glyph: "pdf" },
    sheet: { color: COLORS.sheet, glyph: "sheet" },
    slide: { color: COLORS.slide, glyph: "slide" },
    font: { color: COLORS.font, glyph: "font" },
    binary: { color: COLORS.binary, glyph: "lines" }
  };

  const TAG_COLORS = ["#8e8e93", "#8e8e93", "#34c759", "#af52de", "#0a84ff", "#ffcc00", "#ff3b30", "#ff9500"];

  function escapeText(text) {
    return String(text).replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");
  }

  function folderIcon() {
    return '<svg viewBox="0 0 32 32" aria-hidden="true"><path d="M3 9.5C3 8.12 4.12 7 5.5 7h6.2l2 2.4h10.8C25.88 9.4 27 10.52 27 11.9v10.6c0 1.38-1.12 2.5-2.5 2.5h-19C4.12 25 3 23.88 3 22.5V9.5Z" fill="#f2c14e"/><path d="M3 12.2h24v10.3c0 1.38-1.12 2.5-2.5 2.5h-19C4.12 25 3 23.88 3 22.5V12.2Z" fill="#e5a93a"/></svg>';
  }

  function fileIcon(kind) {
    const style = KIND_STYLE[kind] || KIND_STYLE.binary;
    const glyph = GLYPHS[style.glyph] || GLYPHS.lines;
    return '<svg viewBox="0 0 32 32" aria-hidden="true" style="--file:' + style.color + '">' +
      '<path class="shape" d="M9.5 3.5h8.7L25 10.3V26a2.5 2.5 0 0 1-2.5 2.5H9.5A2.5 2.5 0 0 1 7 26V6a2.5 2.5 0 0 1 2.5-2.5Z"/>' +
      '<path class="fold" d="M18.2 3.5 25 10.3h-4.3a2.5 2.5 0 0 1-2.5-2.5V3.5Z"/>' +
      glyph + '</svg>';
  }

  function sidebarIcon(name) {
    const paths = {
      home: '<path d="M4 14 16 4l12 10"/><path d="M7 13v9h5v-6h8v6h5v-9"/>',
      desktop: '<rect x="3" y="5" width="26" height="16" rx="2"/><path d="M12 25h8"/>',
      document: '<path d="M8 3h11l5 5v21H8z"/><path d="M19 3v5h5"/>',
      download: '<path d="M16 4v16"/><path d="m9 13 7 7 7-7"/><path d="M5 26h22"/>',
      picture: '<rect x="4" y="5" width="24" height="22" rx="2"/><path d="m4 22 7-7 5 5 4-4 8 6"/><circle cx="12" cy="12" r="2"/>',
      music: '<path d="M11 22V7l12-3v15"/><circle cx="8" cy="22" r="3"/><circle cx="20" cy="19" r="3"/>',
      movie: '<rect x="4" y="6" width="24" height="20" rx="2"/><path d="M4 12h24M10 6v20"/>',
      public: '<circle cx="16" cy="16" r="12"/><path d="M4 16h24M16 4c4 4 4 20 0 24M16 4c-4 4-4 20 0 24"/>',
      globe: '<circle cx="16" cy="16" r="12"/><path d="M4 16h24M16 4c4 4 4 20 0 24M16 4c-4 4-4 20 0 24"/>'
    };
    return '<svg viewBox="0 0 32 32" aria-hidden="true" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round">' + (paths[name] || paths.globe) + '</svg>';
  }

  window.FileIcons = { folderIcon, fileIcon, sidebarIcon, TAG_COLORS, escapeText };
})();
