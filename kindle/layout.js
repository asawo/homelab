// Dashboard layout for the E-Ink Dashboard integration, which has no YAML import.
// Paste into the browser console while logged in to Home Assistant. It replaces
// every widget on the display. Positions are for a 1236x1648 Paperwhite (11th gen).
{
  const ENTRY_ID = "YOUR_ENTRY_ID"; // integration > gear icon > Copy dashboard YAML
  const AREA = "YOUR_AREA"; // label only, the forecast uses HA's home location
  const WEATHER = "weather.open_meteo";

  const text = (heading, x, y, w, h, size, weight, extra = {}) => ({
    type: "heading",
    heading,
    x,
    y,
    w,
    h,
    card_style: "none",
    fonts: { heading: { size, weight } },
    ...extra,
  });
  const isState = (state) => ({ condition: "state", entity: WEATHER, state });

  // The heading widget can't centre text or switch icons, so there is one widget
  // per condition and only the matching one is visible. x is measured per label.
  const conditions = {
    "clear-night": { label: "Clear", x: 473, icon: "night" },
    cloudy: { label: "Cloudy", x: 436, icon: "cloudy" },
    exceptional: { label: "Exceptional", x: 333 },
    fog: { label: "Fog", x: 506, icon: "fog" },
    hail: { label: "Hail", x: 503, icon: "hail" },
    lightning: { label: "Lightning", x: 384, icon: "lightning" },
    "lightning-rainy": {
      label: "Thunderstorms",
      x: 251,
      icon: "lightning-rainy",
    },
    partlycloudy: { label: "Partly cloudy", x: 300, icon: "partly-cloudy" },
    pouring: { label: "Pouring", x: 418, icon: "pouring" },
    rainy: { label: "Rainy", x: 466, icon: "rainy" },
    snowy: { label: "Snowy", x: 442, icon: "snowy" },
    "snowy-rainy": { label: "Sleet", x: 479, icon: "snowy-rainy" },
    sunny: { label: "Sunny", x: 453, icon: "sunny" },
    windy: { label: "Windy", x: 454, icon: "windy" },
    "windy-variant": { label: "Windy", x: 454, icon: "windy-variant" },
  };

  // Keeps temperature and icon centred as a pair at each width: 7, 12, -5, -12
  const widths = [
    { range: { above: -0.55, below: 9.45 }, tempX: 166, iconX: 591, size: 400 },
    { range: { above: 9.45 }, tempX: 41, iconX: 695, size: 400 },
    { range: { above: -9.45, below: -0.55 }, tempX: 83, iconX: 663, size: 400 },
    { range: { below: -9.45 }, tempX: 26, iconX: 724, size: 340 },
  ];
  const temperature = `{{ state_attr('${WEATHER}', 'temperature') | float(0) | round(0) | int }}°`;

  // Time of the last successful fetch, with the date if that wasn't today
  const updated =
    `{% set t = state_attr('${WEATHER}', 'last_fetched') | as_datetime(none) %}` +
    "{% if t %}{% set t = t | as_local %}Updated {{ t.strftime('%H:%M' if t.date() == now().date() else '%-d %b %H:%M') }}" +
    "{% else %}Not updated{% endif %}";

  const widgets = [
    text("{{ now().strftime('%A %-d %B') }}", 48, 70, 1140, 100, 68, "regular"),
    text(AREA, 53, 165, 1140, 80, 48, "regular", { heading_style: "subtitle" }),
    ...widths.flatMap(({ range, tempX, iconX, size }) => {
      const inRange = {
        condition: "numeric_state",
        entity: WEATHER,
        attribute: "temperature",
        ...range,
      };
      // The renderer treats a numeric 0 as missing, so match zero as text
      const isZero = {
        ...isState(["0", "0.0", "-0.0"]),
        attribute: "temperature",
      };
      const fits =
        range.above < 0 && range.below > 0
          ? { condition: "or", conditions: [inRange, isZero] }
          : inRange;
      return [
        text(temperature, tempX, 295, 1236 - tempX, 400, size, "bold", {
          visibility: [fits],
        }),
        ...Object.entries(conditions)
          .filter(([, { icon }]) => icon)
          .map(([state, { icon }]) =>
            text("", iconX, 315, 1236 - iconX, 360, 320, "regular", {
              icon: `mdi:weather-${icon}`,
              visibility: [fits, isState(state)],
            }),
          ),
      ];
    }),
    ...Object.entries(conditions).map(([state, { label, x }]) =>
      text(label, x, 710, 1236 - x, 130, 100, "regular", {
        visibility: [isState(state)],
      }),
    ),
    { type: "separator", x: 76, y: 980, w: 1084 },
    {
      type: "weather",
      entity: WEATHER,
      mode: "forecast",
      forecast_days: 5,
      font_size: 100,
      x: 48,
      y: 1060,
      w: 1140,
      card_style: "none",
    },
    {
      type: "device_battery",
      layout: "icon",
      x: 64,
      y: 1566,
      w: 300,
      h: 56,
      card_style: "none",
      color: 119,
      fonts: { label: { size: 32 } },
    },
    text(updated, 48, 1560, 1140, 56, 32, "regular", {
      heading_style: "subtitle",
      heading_align: "right",
    }),
  ];

  await document
    .querySelector("home-assistant")
    .hass.callApi("POST", `eink_dashboard/${ENTRY_ID}/layout`, widgets);
}
