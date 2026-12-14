(() => {
  const api = () => {
    const root = window.TradingViewApi;
    const active = root?._activeChartWidgetWV?.value?.();
    if (typeof active?.getAllShapes === "function") return active;
    const chart = root?.activeChart?.();
    if (typeof chart?.getAllShapes === "function") return chart;
    throw Error("此分頁無法讀取繪圖介面。請開啟商品圖表後重試。");
  };
  const chart = api();
  const rows = [];
  for (const { id, name } of chart.getAllShapes()) {
    const type = name.toLowerCase().replace(/^linetool|_/g, "");
    if (!["rectangle", "longposition", "shortposition"].includes(type)) continue;
    const shape = chart.getShapeById(id);
    const [a, b] = shape.getPoints();
    if (!a || !b || ![a.time,b.time].every(t => Number.isSafeInteger(t) && t > 0)
        || ![a.price,b.price].every(Number.isFinite) || !/^[\w-]{1,40}$/.test(id))
      throw Error("無法讀取 " + name + " 的座標");
    let second = b.price, third = b.price;
    if (type !== "rectangle") {
      const props = shape.getProperties();
      const info = chart._chartWidget?.model()?.mainSeries()?.symbolInfo?.() ?? chart.symbolExt?.();
      if (!info || info.variable_tick_size || info.minmove2 > 0)
        throw Error("無法確認此商品的固定跳動單位");
      const tick = info.minmov / info.pricescale;
      if (![tick, props.stopLevel, props.profitLevel].every(n => Number.isFinite(n) && n > 0))
        throw Error("無法取得部位的停損、目標或跳動單位");
      const direction = type === "longposition" ? 1 : -1;
      second = a.price - direction * props.stopLevel * tick;
      third = a.price + direction * props.profitLevel * tick;
    }
    rows.push([type,id,a.time,b.time,a.price,second,third].join("|"));
  }
  return { symbol: chart.symbol(), rows };
})()
