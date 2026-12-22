// What a push says, apart from the sending so it can be checked alone.

export type Told = {
  token: string;
  accountId: string;
  /** The top category's name. */
  category: string;
  /** Who changed something. */
  person: string;
  /** Whether a note was changed, or only the category's own name, look or sub-categories. */
  aNote: boolean;
};

/** The whole message. Only the person and the top category are named: never a note's title or words. */
export function message({ token, accountId, category, person, aNote }: Told) {
  const what = aNote ? 'changed a note in' : 'made changes in';
  return {
    token,
    notification: { title: category, body: `${person} ${what} ${category}` },
    data: { type: 'change', account_id: accountId },
    android: {
      priority: 'HIGH',
      // One notification per category: a newer one replaces it.
      notification: { channel_id: 'shared_changes', tag: accountId },
    },
  };
}

/** The ids of an asked list: text only, each once, at most 50. */
export function ids(asked: unknown): string[] {
  if (!Array.isArray(asked)) return [];
  return [...new Set(asked.filter((x): x is string => typeof x === 'string'))].slice(0, 50);
}

/** The members to tell about each category, without those who turned its notices off. */
export function listeners(
  members: { account_id: string; user_id: string }[],
  mutes: { account_id: string; user_id: string }[],
): Map<string, Set<string>> {
  const muted = new Set(mutes.map((m) => `${m.account_id} ${m.user_id}`));
  const to = new Map<string, Set<string>>();
  for (const m of members) {
    if (muted.has(`${m.account_id} ${m.user_id}`)) continue;
    to.set(m.account_id, (to.get(m.account_id) ?? new Set()).add(m.user_id));
  }
  return to;
}
