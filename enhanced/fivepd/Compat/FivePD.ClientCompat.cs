using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Text;
using CitizenFX.Core;
using Newtonsoft.Json;

namespace FivePD.EnhancedCompat
{
    public static class ClientCompatibility
    {
        private static readonly char[] LogWordSeparators = { ' ', '.', ',', ':', '-', '/', '\\' };
        private static readonly char[] LogLineSeparators = { ' ', '\r', '\n' };

        public static void Log(int level, string message, object[] parameters)
        {
            message = message ?? string.Empty;
            var extra = new StringBuilder();
            if (parameters != null && parameters.Length != 0)
            {
                string[] placeholders = message.Split(LogWordSeparators, StringSplitOptions.RemoveEmptyEntries)
                    .Where(word => word.StartsWith("{", StringComparison.Ordinal) &&
                        word.EndsWith("}", StringComparison.Ordinal)).ToArray();
                for (int i = 0; i < parameters.Length; i++)
                {
                    if (i >= placeholders.Length)
                    {
                        extra.AppendLine().AppendLine(Describe(parameters[i], true));
                        continue;
                    }

                    string placeholder = placeholders[i];
                    bool structured = placeholder.IndexOf('@') >= 0;
                    string value = Describe(parameters[i], structured);
                    if (structured)
                    {
                        value = string.Join(" ", value.Split(LogLineSeparators, StringSplitOptions.RemoveEmptyEntries));
                    }
                    message = message.Replace(placeholder, value);
                }
            }

            string prefix = level == 0 ? "[FivePD ^5INFO^7]: ^5" :
                level == 1 ? "[FivePD ^3WARNING^7]: ^3" : "[FivePD ^1ERROR^7]: ^1";
            Debug.WriteLine(prefix + message);
            if (extra.Length != 0)
            {
                Debug.WriteLine(extra.ToString());
            }
        }

        private static string Describe(object value, bool structured)
        {
            try
            {
                return structured ? JsonConvert.SerializeObject(value, Formatting.Indented) :
                    value == null ? "null" : value.ToString() ?? string.Empty;
            }
            catch (Exception)
            {
                return value == null ? "null" : value.GetType().FullName;
            }
        }

        public static IEnumerable<T> ExistingServices<T>(Dictionary<string, object> instances)
        {
            return instances.Values.OfType<T>().ToArray();
        }

        public static Action<IDictionary<string, object>, CallbackDelegate> BindMenuInput<T>(
            Action<T, CallbackDelegate> handler)
        {
            return (body, reply) =>
            {
                object raw;
                if (body != null && body.TryGetValue("value", out raw))
                {
                    if (raw is T)
                    {
                        handler((T)raw, reply);
                        return;
                    }

                    // MessagePack can box JSON integers as a smaller or wider integral CLR type.
                    int index;
                    if (typeof(T) == typeof(int) && raw is IConvertible && int.TryParse(
                        Convert.ToString(raw, CultureInfo.InvariantCulture), NumberStyles.Integer,
                        CultureInfo.InvariantCulture, out index))
                    {
                        handler((T)(object)index, reply);
                        return;
                    }
                }

                reply(false);
            };
        }
    }
}
