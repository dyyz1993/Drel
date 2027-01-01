export function searchAPI(rows, query) {
  const term = query.trim().toLowerCase();
  // An exact action wins over generic hits such as the category
  // "Device & sensors". Enter should always open the named action.
  const exact = rows.find(row => row.swift.id.toLowerCase() === term);
  return exact ? [exact] : rows.filter(({swift, en, access, preconditions}) => {
    const fields = [...swift.parameters, ...swift.output, ...swift.events];
    return [swift.id, swift.name, swift.category, swift.summary, swift.symbol, swift.usage,
      en.name, en.category, en.summary, access, ...fields.flatMap(field => [field.name, field.description, field.options]),
      ...Object.values(en.parameters || {}), ...Object.values(en.output || {}), ...Object.values(en.events || {}),
      ...preconditions.flatMap(item => [item.title, item.summary])]
      .join(' ').toLowerCase().includes(term);
  });
}
