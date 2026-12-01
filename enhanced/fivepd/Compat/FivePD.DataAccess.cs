using System;
using System.Collections;
using System.Collections.Generic;
using System.Data;
using System.Globalization;
using System.Linq;
using System.Reflection;
using System.Text.RegularExpressions;

// Binary-compatible subset used by FivePD 2.0. All database operations go
// through ADO.NET. Parameters and result mapping never generate dynamic IL.
[assembly: AssemblyVersion("2.0.0.0")]

namespace Dapper
{
    public sealed class DynamicParameters
    {
        internal sealed class Input
        {
            public string Name;
            public object Value;
            public DbType? Type;
            public ParameterDirection? Direction;
            public int? Size;
            public byte? Precision;
            public byte? Scale;
        }

        private readonly Dictionary<string, Input> inputs =
            new Dictionary<string, Input>(StringComparer.OrdinalIgnoreCase);

        internal IEnumerable<Input> Inputs { get { return inputs.Values; } }

        public void Add(
            string name, object value = null, DbType? dbType = null,
            ParameterDirection? direction = null, int? size = null,
            byte? precision = null, byte? scale = null)
        {
            name = name.TrimStart('@', ':', '?');
            inputs[name] = new Input
            {
                Name = name, Value = value, Type = dbType, Direction = direction,
                Size = size, Precision = precision, Scale = scale
            };
        }

        public void AddDynamicParams(object values)
        {
            if (values == null)
            {
                return;
            }

            var parameters = values as DynamicParameters;
            if (parameters != null)
            {
                foreach (Input input in parameters.Inputs)
                {
                    inputs[input.Name] = input;
                }
                return;
            }

            var pairs = values as IEnumerable<KeyValuePair<string, object>>;
            if (pairs != null)
            {
                foreach (KeyValuePair<string, object> pair in pairs)
                {
                    Add(pair.Key, pair.Value);
                }
                return;
            }

            foreach (PropertyInfo property in values.GetType().GetProperties(
                BindingFlags.Instance | BindingFlags.Public))
            {
                if (property.GetGetMethod() != null && property.GetIndexParameters().Length == 0)
                {
                    Add(property.Name, property.GetValue(values));
                }
            }
        }
    }

    public static class SqlMapper
    {
        public interface ITypeHandler
        {
            object Parse(Type destinationType, object value);
            void SetValue(IDbDataParameter parameter, object value);
        }

        public abstract class TypeHandler<T> : ITypeHandler
        {
            public abstract T Parse(object value);
            public abstract void SetValue(IDbDataParameter parameter, T value);

            object ITypeHandler.Parse(Type destinationType, object value) { return Parse(value); }
            void ITypeHandler.SetValue(IDbDataParameter parameter, object value)
            {
                SetValue(parameter, (T)value);
            }
        }

        private static readonly Dictionary<Type, ITypeHandler> handlers =
            new Dictionary<Type, ITypeHandler>();

        // FivePD emits "IN @name". Ignore occurrences in literals, quoted
        // identifiers and SQL comments when expanding its bound lists.
        private static readonly Regex listToken = new Regex(
            @"'(?:''|\\.|[^'\\])*'|""(?:""""|\\.|[^""\\])*""|\x60(?:\x60\x60|[^\x60])*\x60|--[^\r\n]*|#[^\r\n]*|/\*[\s\S]*?\*/|\bIN\s+@(?<name>[A-Za-z0-9_]+)",
            RegexOptions.IgnoreCase | RegexOptions.CultureInvariant);

        public static void AddTypeHandler<T>(TypeHandler<T> handler)
        {
            lock (handlers)
            {
                handlers[typeof(T)] = handler;
            }
        }

        private static ITypeHandler FindHandler(Type type)
        {
            lock (handlers)
            {
                ITypeHandler handler;
                return handlers.TryGetValue(type, out handler) ? handler : null;
            }
        }

        public static int Execute(
            this IDbConnection connection, string sql, object param = null,
            IDbTransaction transaction = null, int? commandTimeout = null,
            CommandType? commandType = null)
        {
            var batch = param as IEnumerable;
            if (batch != null && !(param is string) && !(param is byte[]) &&
                !(param is IEnumerable<KeyValuePair<string, object>>))
            {
                int count = 0;
                foreach (object row in batch)
                {
                    count += Execute(connection, sql, row, transaction, commandTimeout, commandType);
                }
                return count;
            }
            return Run(connection, sql, param, transaction, commandTimeout,
                commandType, command => command.ExecuteNonQuery());
        }

        public static T ExecuteScalar<T>(
            this IDbConnection connection, string sql, object param = null,
            IDbTransaction transaction = null, int? commandTimeout = null,
            CommandType? commandType = null)
        {
            return Run(connection, sql, param, transaction, commandTimeout,
                commandType, command => (T)ConvertValue(command.ExecuteScalar(), typeof(T)));
        }

        public static T QueryFirstOrDefault<T>(
            this IDbConnection connection, string sql, object param = null,
            IDbTransaction transaction = null, int? commandTimeout = null,
            CommandType? commandType = null)
        {
            return Query<T>(connection, sql, param, transaction, false, commandTimeout, commandType)
                .FirstOrDefault();
        }

        public static IEnumerable<T> Query<T>(
            this IDbConnection connection, string sql, object param = null,
            IDbTransaction transaction = null, bool buffered = true,
            int? commandTimeout = null, CommandType? commandType = null)
        {
            var rows = Read<T>(connection, sql, param, transaction, commandTimeout, commandType, reader =>
            {
                Func<IDataRecord, object> map = MakeMapper(reader, typeof(T), 0, reader.FieldCount, false);
                return row => (T)map(row);
            });
            return buffered ? rows.ToList() : rows;
        }

        public static IEnumerable<TResult> Query<TFirst, TSecond, TResult>(
            this IDbConnection connection, string sql, Func<TFirst, TSecond, TResult> map,
            object param = null, IDbTransaction transaction = null,
            bool buffered = true, string splitOn = "Id", int? commandTimeout = null,
            CommandType? commandType = null)
        {
            return Query(connection, sql, new[] { typeof(TFirst), typeof(TSecond) },
                row => map((TFirst)row[0], (TSecond)row[1]), param, transaction,
                buffered, splitOn, commandTimeout, commandType);
        }

        public static IEnumerable<TResult> Query<TResult>(
            this IDbConnection connection, string sql, Type[] types, Func<object[], TResult> map,
            object param = null, IDbTransaction transaction = null,
            bool buffered = true, string splitOn = "Id", int? commandTimeout = null,
            CommandType? commandType = null)
        {
            var rows = Read<TResult>(connection, sql, param, transaction, commandTimeout, commandType, reader =>
            {
                Func<IDataRecord, object>[] fields = MakeSplitMappers(reader, types, splitOn);
                return readerRow =>
                {
                    var values = new object[fields.Length];
                    for (int i = 0; i < fields.Length; i++)
                    {
                        values[i] = fields[i](readerRow);
                    }
                    return map(values);
                };
            });
            return buffered ? rows.ToList() : rows;
        }

        private static T Run<T>(
            IDbConnection connection, string sql, object param, IDbTransaction transaction,
            int? timeout, CommandType? commandType, Func<IDbCommand, T> operation)
        {
            bool wasClosed = connection.State == ConnectionState.Closed;
            using (IDbCommand command = Prepare(connection, sql, param, transaction, timeout, commandType))
            {
                try
                {
                    if (wasClosed) { connection.Open(); }
                    return operation(command);
                }
                finally
                {
                    if (wasClosed) { connection.Close(); }
                }
            }
        }

        private static IEnumerable<T> Read<T>(
            IDbConnection connection, string sql, object param, IDbTransaction transaction,
            int? timeout, CommandType? commandType, Func<IDataReader, Func<IDataRecord, T>> plan)
        {
            bool wasClosed = connection.State == ConnectionState.Closed;
            using (IDbCommand command = Prepare(connection, sql, param, transaction, timeout, commandType))
            {
                try
                {
                    if (wasClosed) { connection.Open(); }
                    using (IDataReader reader = command.ExecuteReader())
                    {
                        if (!reader.Read())
                        {
                            yield break;
                        }

                        Func<IDataRecord, T> map = plan(reader);
                        do { yield return map(reader); } while (reader.Read());
                    }
                }
                finally
                {
                    if (wasClosed) { connection.Close(); }
                }
            }
        }

        private static IDbCommand Prepare(
            IDbConnection connection, string sql, object param, IDbTransaction transaction,
            int? timeout, CommandType? commandType)
        {
            IDbCommand command = connection.CreateCommand();
            try
            {
                if (transaction != null) { command.Transaction = transaction; }
                if (timeout.HasValue) { command.CommandTimeout = timeout.Value; }
                if (commandType.HasValue) { command.CommandType = commandType.Value; }

                var parameters = param as DynamicParameters;
                if (parameters == null)
                {
                    parameters = new DynamicParameters();
                    parameters.AddDynamicParams(param);
                }
                var inputs = parameters.Inputs.ToDictionary(input => input.Name, StringComparer.OrdinalIgnoreCase);
                var expanded = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
                int suffix = 0;
                command.CommandText = listToken.Replace(sql, match =>
                {
                    Group name = match.Groups["name"];
                    DynamicParameters.Input input;
                    if (!name.Success || !inputs.TryGetValue(name.Value, out input))
                    {
                        return match.Value;
                    }

                    var values = input.Value as IEnumerable;
                    if (values == null || input.Value is string || input.Value is byte[])
                    {
                        return match.Value;
                    }
                    string replacement;
                    if (expanded.TryGetValue(name.Value, out replacement))
                    {
                        return replacement;
                    }

                    var names = new List<string>();
                    foreach (object value in values)
                    {
                        string key;
                        do
                        {
                            key = "__fivepd_in_" + suffix++.ToString(CultureInfo.InvariantCulture);
                        } while (inputs.ContainsKey(key));
                        Bind(command, new DynamicParameters.Input { Name = key, Value = value });
                        names.Add("@" + key);
                    }
                    replacement = names.Count == 0
                        ? "IN (SELECT NULL WHERE 1=0)"
                        : "IN (" + string.Join(",", names) + ")";
                    expanded.Add(name.Value, replacement);
                    return replacement;
                });
                foreach (DynamicParameters.Input input in inputs.Values)
                {
                    if (!expanded.ContainsKey(input.Name)) { Bind(command, input); }
                }
                return command;
            }
            catch
            {
                command.Dispose();
                throw;
            }
        }

        private static void Bind(IDbCommand command, DynamicParameters.Input input)
        {
            IDbDataParameter parameter = command.CreateParameter();
            parameter.ParameterName = input.Name;
            parameter.Direction = input.Direction ?? ParameterDirection.Input;
            if (input.Type.HasValue) { parameter.DbType = input.Type.Value; }
            if (input.Size.HasValue) { parameter.Size = input.Size.Value; }
            if (input.Precision.HasValue) { parameter.Precision = input.Precision.Value; }
            if (input.Scale.HasValue) { parameter.Scale = input.Scale.Value; }
            ITypeHandler handler = input.Value == null ? null : FindHandler(input.Value.GetType());
            if (handler != null)
            {
                handler.SetValue(parameter, input.Value);
            }
            else
            {
                object value = input.Value ?? DBNull.Value;
                if (value.GetType().IsEnum)
                {
                    value = Convert.ChangeType(value, Enum.GetUnderlyingType(value.GetType()), CultureInfo.InvariantCulture);
                }
                parameter.Value = value;
            }
            command.Parameters.Add(parameter);
        }

        private static Func<IDataRecord, object>[] MakeSplitMappers(
            IDataReader reader, Type[] types, string splitOn)
        {
            string[] splits = splitOn.Split(',');
            var maps = new Func<IDataRecord, object>[types.Length];
            int end = reader.FieldCount;
            // Dapper's typed joins split right-to-left to handle repeated Id columns.
            for (int i = types.Length - 1; i >= 0; i--)
            {
                int start = 0;
                if (i > 0)
                {
                    string split = splits[Math.Min(i - 1, splits.Length - 1)].Trim();
                    start = end - 1;
                    while (start > 0 && !reader.GetName(start).Equals(split, StringComparison.OrdinalIgnoreCase))
                    {
                        start--;
                    }
                    if (start == 0)
                    {
                        throw new InvalidOperationException("FivePD query is missing its split column: " + split);
                    }
                }
                maps[i] = MakeMapper(reader, types[i], start, end - start, i != 0);
                end = start;
            }
            return maps;
        }

        private static Func<IDataRecord, object> MakeMapper(
            IDataRecord reader, Type type, int start, int length, bool optional)
        {
            Type scalar = Nullable.GetUnderlyingType(type) ?? type;
            if (FindHandler(scalar) != null || scalar.IsPrimitive || scalar.IsEnum ||
                scalar == typeof(string) || scalar == typeof(byte[]) || scalar == typeof(decimal) ||
                scalar == typeof(Guid) || scalar == typeof(DateTime) ||
                scalar == typeof(DateTimeOffset) || scalar == typeof(TimeSpan))
            {
                return row => ConvertValue(row.GetValue(start), type);
            }

            var columns = new string[length];
            for (int i = 0; i < length; i++) { columns[i] = reader.GetName(start + i); }
            if (type == typeof(object))
            {
                return row =>
                {
                    if (optional && row.IsDBNull(start)) { return null; }
                    var result = new Dictionary<string, object>(StringComparer.Ordinal);
                    for (int i = 0; i < length; i++)
                    {
                        if (!result.ContainsKey(columns[i]))
                        {
                            result.Add(columns[i], row.IsDBNull(start + i) ? null : row.GetValue(start + i));
                        }
                    }
                    return result;
                };
            }

            ConstructorInfo empty = type.GetConstructor(Type.EmptyTypes);
            if (empty == null && !type.IsValueType)
            {
                foreach (ConstructorInfo constructor in type.GetConstructors())
                {
                    ParameterInfo[] arguments = constructor.GetParameters();
                    if (arguments.Length != length ||
                        !arguments.Select(arg => arg.Name).SequenceEqual(columns, StringComparer.OrdinalIgnoreCase))
                    {
                        continue;
                    }
                    return row =>
                    {
                        if (optional && row.IsDBNull(start)) { return null; }
                        var values = new object[length];
                        for (int i = 0; i < length; i++)
                        {
                            values[i] = ConvertValue(row.GetValue(start + i), arguments[i].ParameterType);
                        }
                        return constructor.Invoke(values);
                    };
                }
                throw new InvalidOperationException("No matching FivePD record constructor for " + type.FullName);
            }

            PropertyInfo[] properties = type.GetProperties(BindingFlags.Public | BindingFlags.Instance);
            var setters = new PropertyInfo[length];
            for (int i = 0; i < length; i++)
            {
                string column = columns[i];
                setters[i] = properties.FirstOrDefault(property =>
                    property.GetSetMethod() != null &&
                    property.GetIndexParameters().Length == 0 &&
                    property.Name.Equals(column, StringComparison.OrdinalIgnoreCase));
            }
            return row =>
            {
                if (optional && row.IsDBNull(start)) { return null; }
                object value = Activator.CreateInstance(type);
                for (int i = 0; i < length; i++)
                {
                    PropertyInfo setter = setters[i];
                    if (setter != null && !row.IsDBNull(start + i))
                    {
                        setter.SetValue(value, ConvertValue(row.GetValue(start + i), setter.PropertyType));
                    }
                }
                return value;
            };
        }

        private static object ConvertValue(object value, Type type)
        {
            Type target = Nullable.GetUnderlyingType(type) ?? type;
            if (value == null || value == DBNull.Value)
            {
                return type.IsValueType && target == type ? Activator.CreateInstance(type) : null;
            }
            ITypeHandler handler = FindHandler(target);
            if (handler != null) { return handler.Parse(target, value); }
            if (target.IsInstanceOfType(value)) { return value; }
            if (target.IsEnum)
            {
                string name = value as string;
                return name != null ? Enum.Parse(target, name, true) : Enum.ToObject(target,
                    Convert.ChangeType(value, Enum.GetUnderlyingType(target), CultureInfo.InvariantCulture));
            }
            if (target == typeof(Guid))
            {
                var bytes = value as byte[];
                return bytes != null ? new Guid(bytes) : Guid.Parse(value.ToString());
            }
            if (target == typeof(char) && value is string) { return ((string)value)[0]; }
            return Convert.ChangeType(value, target, CultureInfo.InvariantCulture);
        }
    }
}
