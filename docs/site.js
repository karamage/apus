// フレームワークなし。地平線の光点、飛跡の描画、コピーボタンだけ
(() => {
  const reduce = matchMedia("(prefers-reduced-motion: reduce)").matches;

  // 上端の地平線：スクロール量に合わせて光点が左から右へ飛ぶ
  const comet = document.querySelector(".horizon i");
  if (comet && !reduce) {
    let ticking = false;
    const update = () => {
      const max = document.documentElement.scrollHeight - innerHeight;
      comet.parentElement.style.setProperty("--p", max > 0 ? (scrollY / max).toFixed(4) : "0");
      ticking = false;
    };
    addEventListener("scroll", () => { if (!ticking) { ticking = true; requestAnimationFrame(update); } }, { passive: true });
    update();
  }

  // 飛跡：アプリのウェルカム画面と同じ一本の線。右下から昇り、一度旋回して地平線へ抜ける
  const svg = document.querySelector("svg.flight");
  if (svg) {
    const draw = () => {
      const w = svg.clientWidth, h = svg.clientHeight;
      const P = (x, y) => `${(x * w).toFixed(1)},${(y * h).toFixed(1)}`;
      const d = `M${P(1.02, 0.86)} C${P(0.88, 0.86)} ${P(0.74, 0.74)} ${P(0.69, 0.60)}`
        + ` C${P(0.64, 0.46)} ${P(0.75, 0.37)} ${P(0.80, 0.42)}`
        + ` C${P(0.85, 0.47)} ${P(0.82, 0.56)} ${P(0.76, 0.54)}`
        + ` C${P(0.67, 0.51)} ${P(0.60, 0.22)} ${P(0.57, -0.02)}`;
      svg.setAttribute("viewBox", `0 0 ${w} ${h}`);
      svg.querySelectorAll("path").forEach((p) => p.setAttribute("d", d));
      return svg.querySelector("path.core").getTotalLength();
    };
    const length = draw();
    if (!reduce) {
      svg.querySelectorAll("path").forEach((p) => {
        p.style.strokeDasharray = `${length}`;
        p.style.strokeDashoffset = `${length}`;
        p.animate([{ strokeDashoffset: length }, { strokeDashoffset: 0 }], {
          duration: 2400, delay: 250, easing: "cubic-bezier(.45,.05,.2,1)", fill: "forwards",
        });
      });
    }
    let resizeTimer;
    addEventListener("resize", () => {
      clearTimeout(resizeTimer);
      resizeTimer = setTimeout(() => {
        const len = draw();
        svg.querySelectorAll("path").forEach((p) => { p.getAnimations().forEach((a) => a.finish()); p.style.strokeDasharray = `${len}`; p.style.strokeDashoffset = "0"; });
      }, 120);
    });
  }

  // コピー
  document.querySelectorAll("[data-copy]").forEach((button) => {
    button.addEventListener("click", async () => {
      const text = document.querySelector(button.dataset.copy).innerText
        .split("\n").map((l) => l.replace(/^\$ /, "")).filter((l) => l && !l.startsWith("#")).join("\n");
      try {
        await navigator.clipboard.writeText(text);
        const label = button.textContent;
        button.textContent = button.dataset.done || "Copied";
        setTimeout(() => { button.textContent = label; }, 1600);
      } catch { /* クリップボードが使えない環境では何もしない */ }
    });
  });
})();
