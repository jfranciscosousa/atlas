import {
  queryOptions,
  useMutation,
  useSuspenseQuery,
  type UseSuspenseQueryOptions,
  type DataTag,
  type QueryClient,
  type QueryKey,
} from "@tanstack/react-query";

import { rpcOptions } from "./rpc.ts";

type Result<T> =
  | { success: true; data: T }
  | { success: false; errors: { message?: string }[] };

type Action = (config: any) => Promise<Result<any>>;
type DeepPartial<T> = T extends object
  ? { [K in keyof T]?: DeepPartial<T[K]> }
  : T;

// Actions are functions, which cannot be query keys. Each gets a stable id instead.
const ids = new WeakMap<Action, string>();
let nextId = 0;
function actionId(action: Action) {
  let id = ids.get(action);
  if (!id) ids.set(action, (id = `${action.name}#${nextId++}`));
  return id;
}

/**
 * Key prefix for an action. Pass a partial config to invalidate a group of queries.
 * Actions without input need a `scope`, such as the user ID, so that users never share a cache.
 */
export function rpcKey<A extends Action>(
  action: A,
  config?: Parameters<A>[0] | DeepPartial<Parameters<A>[0]>,
  scope?: unknown
): QueryKey {
  const key = [actionId(action), config ?? {}];
  // Without a scope the key stays a prefix of every scoped key, so invalidation still matches.
  return scope === undefined ? key : [...key, scope];
}

function unwrap<T>(result: Result<T>, fallback: string) {
  if (!result.success) throw new Error(result.errors[0]?.message ?? fallback);
  return result.data;
}

// Adds the CSRF header and the abort signal. The cast keeps the action's own generics.
function withTransport<A extends Action>(
  action: A,
  meta: Parameters<typeof rpcOptions>[0],
  signal?: AbortSignal
) {
  const transport = rpcOptions(meta);
  return ((config: object) =>
    action({
      ...config,
      ...transport,
      fetchOptions: { ...transport.fetchOptions, signal },
    })) as A;
}

// Currying preserves the generated action's generic result for the selected fields.
export function rpcQuery<C extends object, T>(
  action: (config: C) => Promise<Result<T>>
) {
  return (
    config: C,
    fallback: string,
    {
      scope,
      ...options
    }: { scope?: unknown; staleTime?: number; retry?: boolean } = {}
  ) =>
    queryOptions({
      queryKey: rpcKey(action, config, scope),
      queryFn: async ({ signal, meta }) =>
        unwrap(await withTransport(action, meta, signal)(config), fallback),
      retry: false,
      ...options,
    });
}

export function suspenseHook<Args extends unknown[], T>(
  options: (...args: Args) => UseSuspenseQueryOptions<T>
) {
  return function useResource(...args: Args) {
    return useSuspenseQuery(options(...args));
  };
}

// A refetch must not replace a document owned by a live editor.
export const liveDocument = { staleTime: Infinity };

// Live editors own section JSON. A metadata write must not replace it or seed a partial record.
export function metadataWrite<T extends { id: string }>(
  {
    queryKey,
  }: {
    queryKey: DataTag<QueryKey, T, Error>;
  },
  ...invalidate: QueryKey[]
) {
  function onSuccess(data: Partial<T>, client: QueryClient) {
    const metadata = Object.fromEntries(
      Object.entries(data).filter(
        ([key]) => key !== "id" && !key.endsWith("Json")
      )
    );
    client.setQueryData(queryKey, current =>
      current && (!data.id || current.id === data.id)
        ? { ...current, ...metadata }
        : current
    );
  }
  return { onSuccess, invalidate };
}

// The destination reloads the list on the next visit. Refetching now would flash the new row.
export function useCreateAndOpen<const Input, Variables = void>(
  action: (config: {
    input: Input;
    fields: ["id"];
  }) => Promise<Result<{ id: string }>>,
  input: (variables: Variables) => Input,
  fallback: string
) {
  return useRpcMutation(
    action,
    (run, variables: Variables) =>
      run({ input: input(variables), fields: ["id"] }),
    fallback
  );
}

/** `invalidate` lists keys from `rpcKey` to refetch after success. */
export function useRpcMutation<A extends Action, T, V>(
  action: A,
  call: (run: A, variables: V) => Promise<Result<T>>,
  fallback: string,
  {
    invalidate = [],
    onSuccess,
  }: {
    invalidate?: QueryKey[];
    onSuccess?: (data: T, queryClient: QueryClient) => unknown;
  } = {}
) {
  return useMutation({
    mutationKey: rpcKey(action),
    mutationFn: async (variables: V, { meta }) =>
      unwrap(await call(withTransport(action, meta), variables), fallback),
    onSuccess: async (data, _variables, _result, { client: queryClient }) => {
      await onSuccess?.(data, queryClient);
      await Promise.all(
        invalidate.map(queryKey => queryClient.invalidateQueries({ queryKey }))
      );
    },
  });
}
