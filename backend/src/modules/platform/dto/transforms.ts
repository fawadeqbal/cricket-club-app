/** Trims strings and leaves anything else for the validators to refuse. */
export const trim = ({ value }: { value: unknown }) =>
  typeof value === 'string' ? value.trim() : value;

/** Set and not null (`@IsOptional()` would also let null through). */
export const present = (_: object, value: unknown) => value !== undefined;
