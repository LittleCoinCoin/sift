/**
 * Field entries in the order of the schema keys configured in Settings.
 *
 * The backend stores fields in a HashMap, so their incoming order is arbitrary.
 * Fields no longer in the schema (receipts processed before it was edited) come
 * last, alphabetically, so that their order stays stable too.
 */
export function orderFields(
  fields: Record<string, string>,
  schemaKeys: readonly string[],
): [string, string][] {
  const rank = (key: string) => {
    const i = schemaKeys.indexOf(key);
    return i === -1 ? schemaKeys.length : i;
  };
  return Object.entries(fields).sort(
    ([a], [b]) => rank(a) - rank(b) || a.localeCompare(b),
  );
}
