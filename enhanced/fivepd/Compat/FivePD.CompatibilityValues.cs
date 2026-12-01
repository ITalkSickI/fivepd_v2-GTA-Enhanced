using System;
using System.Collections.Generic;
using CitizenFX.Core;
using Newtonsoft.Json.Linq;

namespace FivePD.EnhancedCompat
{
    public static class CompatibilityValues
    {
        public static string ReadLocalization(object localization, string path)
        {
            object current = localization;
            foreach (string segment in path.Split('.'))
            {
                var json = current as JObject;
                if (json != null)
                {
                    current = json[segment];
                    continue;
                }
                var dictionary = current as IDictionary<string, object>;
                if (dictionary == null || !dictionary.TryGetValue(segment, out current))
                {
                    return path;
                }
            }
            var scalar = current as JValue;
            return (scalar == null ? current as string : (string)scalar) ?? path;
        }

        public static T ReadState<T>(StateBag state, string key, T fallback)
        {
            T value;
            return state != null && TryReadState((object)state.Get(key), out value) ? value : fallback;
        }

        public static bool TryReadState<T>(object value, out T typed)
        {
            if (value is T)
            {
                typed = (T)value;
                return true;
            }
            if (typeof(T).IsEnum && value != null)
            {
                TypeCode code = Type.GetTypeCode(value.GetType());
                if (code >= TypeCode.SByte && code <= TypeCode.UInt64)
                {
                    typed = (T)Enum.ToObject(typeof(T), value);
                    return true;
                }
            }

            typed = default(T);
            return false;
        }
    }
}
