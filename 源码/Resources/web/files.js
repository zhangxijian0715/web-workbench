(function () {
  const listEl = document.getElementById("list");
  const emptyEl = document.getElementById("empty");
  const crumbsEl = document.getElementById("crumbs");
  const backEl = document.getElementById("back");
  const placesEl = document.getElementById("places");
  const pathForm = document.getElementById("pathForm");
  const pathInput = document.getElementById("pathInput");
  const pathError = document.getElementById("pathError");
  const mainEl = document.getElementById("main");

  const state = {
    path: new URLSearchParams(location.search).get("path") || "",
    select: new URLSearchParams(location.search).get("select") || "",
    items: [],
    quick: [],
    sortKey: "name",
    sortDir: "asc"
  };

  function joinPath(base, name) {
    return base ? base + "/" + name : name;
  }

  function parentPath(path) {
    return path.split("/").filter(Boolean).slice(0, -1).join("/");
  }

  function encodePath(path) {
    return path.split("/").map(encodeURIComponent).join("/");
  }

  function formatSize(bytes, isDir) {
    if (isDir) return "";
    if (bytes < 1024) return bytes + " B";
    const units = ["KB", "MB", "GB", "TB"];
    let value = bytes / 1024;
    let index = 0;
    while (value >= 1024 && index < units.length - 1) {
      value /= 1024;
      index += 1;
    }
    return (value >= 100 ? value.toFixed(0) : value.toFixed(1)) + " " + units[index];
  }

  function compare(a, b) {
    const direction = state.sortDir === "asc" ? 1 : -1;
    if (a.dir !== b.dir) return a.dir ? -1 : 1;
    let result = 0;
    switch (state.sortKey) {
      case "tags": {
        const at = (a.tags || []).map(t => t.name).join(",");
        const bt = (b.tags || []).map(t => t.name).join(",");
        if (at && !bt) return -1;
        if (!at && bt) return 1;
        result = at.localeCompare(bt, "zh-Hans-CN", { numeric: true });
        break;
      }
      case "mtime":
        result = (a.mtime_ts || 0) - (b.mtime_ts || 0);
        break;
      case "size":
        result = (a.size || 0) - (b.size || 0);
        break;
      default:
        result = a.name.localeCompare(b.name, "zh-Hans-CN", { numeric: true, sensitivity: "base" });
    }
    if (result === 0) {
      return a.name.localeCompare(b.name, "zh-Hans-CN", { numeric: true }) * direction;
    }
    return result * direction;
  }

  function renderPlaces() {
    placesEl.innerHTML = "";
    state.quick.forEach(item => {
      const button = document.createElement("button");
      button.type = "button";
      button.className = "side-item" + (item.path === state.path ? " active" : "");
      button.title = item.label;
      button.innerHTML = FileIcons.sidebarIcon(item.icon || "folder");
      const label = document.createElement("span");
      label.textContent = item.label;
      button.appendChild(label);
      button.addEventListener("click", () => load(item.path, null, true));
      placesEl.appendChild(button);
    });
  }

  function renderCrumbs() {
    crumbsEl.innerHTML = "";
    const segments = [{ name: "~", path: "" }];
    let acc = "";
    state.path.split("/").filter(Boolean).forEach(part => {
      acc = acc ? acc + "/" + part : part;
      segments.push({ name: part, path: acc });
    });
    segments.forEach((segment, index) => {
      if (index > 0) {
        const sep = document.createElement("span");
        sep.className = "sep";
        sep.textContent = "/";
        crumbsEl.appendChild(sep);
      }
      const button = document.createElement("button");
      button.type = "button";
      button.className = "crumb" + (index === segments.length - 1 ? " current" : "");
      button.textContent = segment.name;
      button.addEventListener("click", () => load(segment.path));
      crumbsEl.appendChild(button);
    });
    backEl.disabled = !state.path;
  }

  function updateSortHeaders() {
    document.querySelectorAll(".sort").forEach(button => {
      const active = button.dataset.key === state.sortKey;
      button.classList.toggle("active", active);
      button.querySelector(".arrow").textContent = active ? (state.sortDir === "asc" ? "↑" : "↓") : "";
    });
  }

  function renderList() {
    listEl.innerHTML = "";
    updateSortHeaders();
    const items = [...state.items].sort(compare);
    emptyEl.classList.toggle("hidden", items.length > 0);
    items.forEach(item => {
      const nextPath = joinPath(state.path, item.name);
      const row = document.createElement(item.dir ? "button" : "a");
      row.className = "row";
      row.dataset.name = item.name;
      if (item.dir) {
        row.type = "button";
        row.addEventListener("click", () => load(nextPath));
      } else {
        row.href = "/~/" + encodePath(nextPath);
        row.target = "_blank";
        row.rel = "noopener";
      }

      const name = document.createElement("span");
      name.className = "name";
      const icon = document.createElement("span");
      icon.className = "icon";
      icon.innerHTML = item.dir ? FileIcons.folderIcon() : FileIcons.fileIcon(item.kind);
      const label = document.createElement("span");
      label.className = "label";
      label.textContent = item.name;
      label.title = item.name;
      name.append(icon, label);

      const tags = document.createElement("span");
      tags.className = "tags col-tags";
      (item.tags || []).forEach(tag => {
        const chip = document.createElement("span");
        chip.className = "tag";
        chip.title = tag.name;
        const dot = document.createElement("i");
        dot.style.setProperty("--tag", FileIcons.TAG_COLORS[tag.color] || FileIcons.TAG_COLORS[0]);
        chip.appendChild(dot);
        chip.appendChild(document.createTextNode(tag.name));
        tags.appendChild(chip);
      });

      const date = document.createElement("span");
      date.className = "meta";
      date.textContent = item.mtime || "";

      const size = document.createElement("span");
      size.className = "meta";
      size.textContent = formatSize(item.size || 0, item.dir);

      row.append(name, tags, date, size);
      listEl.appendChild(row);
    });
  }

  function highlight(name) {
    const row = listEl.querySelector('[data-name="' + CSS.escape(name) + '"]');
    if (!row) return;
    row.classList.add("target");
    row.scrollIntoView({ block: "center", behavior: "smooth" });
  }

  async function load(path, select, push) {
    const response = await fetch("/__api/list?path=" + encodeURIComponent(path), { cache: "no-store" });
    const data = await response.json().catch(() => ({}));
    if (!response.ok) {
      showError(data.error || "无法打开这个路径");
      return false;
    }
    clearError();
    state.path = data.path || "";
    state.items = data.items || [];
    state.quick = data.quick_access || state.quick;
    pathInput.value = state.path;
    renderPlaces();
    renderCrumbs();
    renderList();
    if (select) {
      setTimeout(() => highlight(select), 50);
    }
    if (push !== false) {
      const url = new URL(location.href);
      url.searchParams.set("path", state.path);
      history.replaceState(null, "", url.toString());
    }
    mainEl.scrollTop = 0;
    return true;
  }

  function showError(message) {
    pathError.textContent = message;
  }

  function clearError() {
    pathError.textContent = "";
  }

  document.querySelectorAll(".sort").forEach(button => {
    button.addEventListener("click", () => {
      const key = button.dataset.key;
      if (state.sortKey === key) {
        state.sortDir = state.sortDir === "asc" ? "desc" : "asc";
      } else {
        state.sortKey = key;
        state.sortDir = button.dataset.dir || "asc";
      }
      renderList();
    });
  });

  backEl.addEventListener("click", () => {
    if (state.path) load(parentPath(state.path));
  });

  pathForm.addEventListener("submit", async event => {
    event.preventDefault();
    const input = pathInput.value.trim();
    if (!input) {
      load("");
      return;
    }
    const response = await fetch("/__api/resolve?path=" + encodeURIComponent(input), { cache: "no-store" });
    const data = await response.json().catch(() => ({}));
    if (!response.ok) {
      showError(data.error || "路径不存在");
      return;
    }
    const select = typeof data.select === "string" ? data.select : null;
    if (data.directory === state.path) {
      if (select) highlight(select);
      clearError();
      return;
    }
    await load(data.directory, select);
  });

  document.addEventListener("keydown", event => {
    if ((event.metaKey || event.ctrlKey) && event.shiftKey && event.key.toLowerCase() === "g") {
      event.preventDefault();
      pathInput.focus();
      pathInput.select();
    }
  });

  load(state.path, state.select || null);
})();
