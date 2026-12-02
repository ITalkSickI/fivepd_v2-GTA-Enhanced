using System;
using System.IO;
using System.Linq;
using Mono.Cecil;
using Mono.Cecil.Cil;

namespace FivePD.EnhancedCompat.Build
{
    internal static partial class PatchFivePDServer
    {
        private const string AppDomainCurrent =
            "System.AppDomain System.AppDomain::get_CurrentDomain()";
        private const string AppDomainBaseDirectory =
            "System.String System.AppDomain::get_BaseDirectory()";
        private const string GetCurrentResourceName =
            "System.String CitizenFX.Core.Native.API::GetCurrentResourceName()";
        private const string GetResourcePath =
            "System.String CitizenFX.Core.Native.API::GetResourcePath(System.String)";

        private static int Main(string[] args)
        {
            if (args.Length == 4 && args[0] == "--patch-client")
            {
                string originalClient = Path.GetFullPath(args[1]);
                string enhancedClient = Path.GetFullPath(args[2]);
                using (var clientResolver = new DefaultAssemblyResolver())
                using (ModuleDefinition client =
                    ReadClientForPatch(originalClient, enhancedClient, clientResolver))
                using (ModuleDefinition bridge = ModuleDefinition.ReadModule(Path.GetFullPath(args[3])))
                {
                    FixInitOnlyBackingFields(client);
                    FixClientCompatibility(client, bridge);
                    client.Write(enhancedClient);
                }
                return 0;
            }

            if (args.Length == 4 &&
                args[0] == "--neutralize-pinvoke")
            {
                return NeutralizePInvokeAssembly(args);
            }

            if (args.Length != 3)
            {
                Console.Error.WriteLine(
                    "Usage: PatchFivePDServer <original.dll> <enhanced.dll> <resource-files.dll>\n" +
                    "   or: PatchFivePDServer --patch-client <original.dll> <enhanced.dll> <bridge.dll>\n" +
                    "   or: PatchFivePDServer --neutralize-pinvoke " +
                    "<original.dll> <enhanced.dll> <expected-count>");
                return 2;
            }

            string input = Path.GetFullPath(args[0]);
            string output = Path.GetFullPath(args[1]);

            DefaultAssemblyResolver resolver = new DefaultAssemblyResolver();
            resolver.AddSearchDirectory(Path.GetDirectoryName(input));
            resolver.AddSearchDirectory(Path.GetDirectoryName(output));
            ReaderParameters readerParameters = new ReaderParameters
            {
                AssemblyResolver = resolver
            };

            using (ModuleDefinition module =
                ModuleDefinition.ReadModule(input, readerParameters))
            using (ModuleDefinition resourceFiles =
                ModuleDefinition.ReadModule(Path.GetFullPath(args[2])))
            {
                FixInitOnlyBackingFields(module);
                DisableLegacySqlitePInvoke(module);
                RedirectBaseDirectoryToResource(module);
                RedirectServerRuntimeDirectory(module);
                RetargetSqliteFacades(module);
                ExposeEnhancedCompatibilityMembers(module);
                RedirectResourceFiles(module, resourceFiles);
                FixCalloutDepartmentJoin(module);
                FixServerCompatibility(module, resourceFiles);
                module.Write(output);
            }

            resolver.Dispose();

            Console.WriteLine("Patched " + output);
            return 0;
        }

        private static ModuleDefinition ReadClientForPatch(
            string input, string output, DefaultAssemblyResolver resolver)
        {
            resolver.AddSearchDirectory(Path.GetDirectoryName(input));
            resolver.AddSearchDirectory(Path.GetDirectoryName(output));
            return ModuleDefinition.ReadModule(input, new ReaderParameters
            {
                AssemblyResolver = resolver
            });
        }

        private static void FixInitOnlyBackingFields(ModuleDefinition module)
        {
            int count = 0;
            foreach (TypeDefinition type in module.Types.SelectMany(AllTypes))
            {
                foreach (PropertyDefinition property in type.Properties)
                {
                    MethodDefinition setter = property.SetMethod;
                    if (setter == null || !setter.HasBody || setter.IsStatic)
                    {
                        continue;
                    }

                    RequiredModifierType modifier = setter.ReturnType as RequiredModifierType;
                    if (modifier == null ||
                        modifier.ModifierType.FullName != "System.Runtime.CompilerServices.IsExternalInit")
                    {
                        continue;
                    }

                    FieldDefinition field = type.Fields.FirstOrDefault(candidate =>
                        candidate.Name == "<" + property.Name + ">k__BackingField" &&
                        candidate.IsPrivate && candidate.IsInitOnly && !candidate.IsStatic &&
                        candidate.CustomAttributes.Any(attribute =>
                            attribute.AttributeType.FullName ==
                            "System.Runtime.CompilerServices.CompilerGeneratedAttribute"));
                    if (field == null || !setter.Body.Instructions.Any(instruction =>
                    {
                        FieldReference store = instruction.Operand as FieldReference;
                        return instruction.OpCode == OpCodes.Stfld && store != null &&
                            store.Resolve() == field;
                    }))
                    {
                        continue;
                    }

                    // The Enhanced verifier rejects stfld on an initonly field
                    // outside a constructor, including in an init accessor.
                    // Keep the setter's IsExternalInit modifier and public API.
                    field.IsInitOnly = false;
                    count++;
                }
            }

            if (count == 0)
            {
                throw new InvalidOperationException(
                    "No original FivePD init-only backing fields found in " + module.Name);
            }
            Console.WriteLine("Fixed " + count + " init accessors in " + module.Assembly.Name.Name);
        }

        private static int NeutralizePInvokeAssembly(string[] args)
        {
            string input = Path.GetFullPath(args[1]);
            string output = Path.GetFullPath(args[2]);
            int expectedCount;
            if (!int.TryParse(args[3], out expectedCount))
            {
                throw new ArgumentException(
                    "The expected P/Invoke count must be an integer.");
            }

            DefaultAssemblyResolver resolver = new DefaultAssemblyResolver();
            resolver.AddSearchDirectory(Path.GetDirectoryName(input));
            resolver.AddSearchDirectory(Path.GetDirectoryName(output));
            ReaderParameters readerParameters = new ReaderParameters
            {
                AssemblyResolver = resolver
            };

            using (ModuleDefinition module =
                ModuleDefinition.ReadModule(input, readerParameters))
            {
                int count = 0;
                foreach (TypeDefinition type in
                    module.Types.SelectMany(AllTypes))
                {
                    foreach (MethodDefinition method in type.Methods)
                    {
                        if (!method.IsPInvokeImpl)
                        {
                            continue;
                        }

                        ReplacePInvokeWithSafeDefault(method);
                        count++;
                    }
                }

                if (count != expectedCount)
                {
                    throw new InvalidOperationException(
                        "Expected " + expectedCount +
                        " P/Invoke methods, found " + count + ".");
                }

                module.Write(output);
                Console.WriteLine(
                    "Neutralized " + count + " P/Invoke methods in " + output);
            }

            resolver.Dispose();

            return 0;
        }

        private static void ReplacePInvokeWithSafeDefault(
            MethodDefinition method)
        {
            method.PInvokeInfo = null;
            method.Attributes &= ~MethodAttributes.PInvokeImpl;
            method.ImplAttributes = MethodImplAttributes.IL |
                                    MethodImplAttributes.Managed;
            method.Body = new MethodBody(method);
            method.Body.InitLocals = true;
            ILProcessor il = method.Body.GetILProcessor();

            foreach (ParameterDefinition parameter in method.Parameters)
            {
                ByReferenceType byReference =
                    parameter.ParameterType as ByReferenceType;
                if (byReference == null)
                {
                    continue;
                }

                il.Append(il.Create(OpCodes.Ldarg, parameter));
                if (byReference.ElementType.IsValueType ||
                    byReference.ElementType.IsGenericParameter)
                {
                    il.Append(il.Create(
                        OpCodes.Initobj,
                        byReference.ElementType));
                }
                else
                {
                    il.Append(il.Create(OpCodes.Ldnull));
                    il.Append(il.Create(OpCodes.Stind_Ref));
                }
            }

            TypeReference returnType = method.ReturnType;
            if (returnType.MetadataType != MetadataType.Void)
            {
                if (returnType.IsPointer || returnType.IsByReference)
                {
                    il.Append(il.Create(OpCodes.Ldc_I4_0));
                    il.Append(il.Create(OpCodes.Conv_U));
                }
                else if (returnType.IsValueType || returnType.IsGenericParameter)
                {
                    VariableDefinition value =
                        new VariableDefinition(returnType);
                    method.Body.Variables.Add(value);
                    il.Append(il.Create(OpCodes.Ldloca, value));
                    il.Append(il.Create(OpCodes.Initobj, returnType));
                    il.Append(il.Create(OpCodes.Ldloc, value));
                }
                else
                {
                    il.Append(il.Create(OpCodes.Ldnull));
                }
            }

            il.Append(il.Create(OpCodes.Ret));
        }

        private static void DisableLegacySqlitePInvoke(ModuleDefinition module)
        {
            TypeDefinition loader = module.GetType(
                "FivePD.Server.Database.SqliteNativeLoader");
            if (loader == null)
            {
                throw new InvalidOperationException(
                    "SqliteNativeLoader was not found. The FivePD binary changed.");
            }

            MethodDefinition nativeLoad = loader.Methods.FirstOrDefault(
                method => method.Name == "LoadLibrary");
            if (nativeLoad == null)
            {
                throw new InvalidOperationException(
                    "SqliteNativeLoader.LoadLibrary was not found.");
            }

            nativeLoad.PInvokeInfo = null;
            nativeLoad.Attributes &= ~MethodAttributes.PInvokeImpl;
            nativeLoad.ImplAttributes = MethodImplAttributes.IL |
                                        MethodImplAttributes.Managed;
            nativeLoad.Body = new MethodBody(nativeLoad);
            ILProcessor il = nativeLoad.Body.GetILProcessor();
            il.Append(il.Create(OpCodes.Ldc_I4_0));
            il.Append(il.Create(OpCodes.Conv_I));
            il.Append(il.Create(OpCodes.Ret));
        }

        private static void RedirectBaseDirectoryToResource(ModuleDefinition module)
        {
            MethodReference getCurrentResourceName = FindMethodReference(
                module,
                GetCurrentResourceName);
            MethodReference getResourcePath = FindMethodReference(
                module,
                GetResourcePath);

            int replacements = 0;
            foreach (TypeDefinition type in module.Types.SelectMany(AllTypes))
            {
                foreach (MethodDefinition method in type.Methods)
                {
                    if (!method.HasBody)
                    {
                        continue;
                    }

                    var instructions = method.Body.Instructions;
                    for (int index = 0; index + 1 < instructions.Count; index++)
                    {
                        MethodReference first =
                            instructions[index].Operand as MethodReference;
                        MethodReference second =
                            instructions[index + 1].Operand as MethodReference;

                        if (first != null && second != null &&
                            first.FullName == AppDomainCurrent &&
                            second.FullName == AppDomainBaseDirectory)
                        {
                            instructions[index].OpCode = OpCodes.Call;
                            instructions[index].Operand = getCurrentResourceName;
                            instructions[index + 1].OpCode = OpCodes.Call;
                            instructions[index + 1].Operand = getResourcePath;
                            replacements++;
                        }
                    }
                }
            }

            if (replacements != 2)
            {
                throw new InvalidOperationException(
                    "Expected two BaseDirectory uses, found " + replacements + ".");
            }
        }

        private static void RetargetSqliteFacades(ModuleDefinition module)
        {
            RetargetAssemblyReference(
                module,
                "System.Data.SQLite",
                new Version(2, 0, 2, 0));
            RetargetAssemblyReference(
                module,
                "SQLitePCLRaw.batteries_v2",
                new Version(3, 0, 5, 3129));
        }

        private static void RedirectResourceFiles(
            ModuleDefinition module, ModuleDefinition resourceFiles)
        {
            TypeDefinition bridge = resourceFiles.GetType(
                "FivePD.EnhancedCompat.ResourceFiles");
            TypeDefinition locator = module.GetType("FivePD.Server.FilesystemAddonLocator");
            TypeDefinition addons = module.GetType("FivePD.Server.Services.Addons.AddonMetadataService");
            TypeDefinition localization = module.GetType("FivePD.Server.Services.LocalizationService");
            TypeDefinition license = module.GetType("FivePD.Server.LicenseHandler");

            RedirectConfigFiles(module, bridge);
            FixDatabaseBootstrap(module, bridge);

            MethodDefinition locate = locator.Methods.Single(method => method.Name == "GetAddons");
            ILProcessor il = ResetBody(locate);
            LoadInstanceField(il, locator, "_logger");
            il.Emit(OpCodes.Call, ImportBridgeMethod(module, bridge, "GetAddons"));
            il.Emit(OpCodes.Ret);

            // These private members belong exclusively to the replaced directory scanner.
            foreach (MethodDefinition method in locator.Methods.Where(method =>
                method.IsStatic || method.Name == "FindAddonsInDirectory").ToArray())
            {
                locator.Methods.Remove(method);
            }
            foreach (FieldDefinition field in locator.Fields.Where(field => field.IsStatic).ToArray())
            {
                locator.Fields.Remove(field);
            }
            locator.NestedTypes.Clear();

            MethodDefinition register = addons.Methods.Single(method =>
                method.Name.EndsWith(".LoadAssemblies", StringComparison.Ordinal));
            il = ResetBody(register);
            LoadInstanceField(il, addons, "_definitions");
            il.Emit(OpCodes.Ldarg_1);
            LoadInstanceField(il, addons, "_logger");
            il.Emit(OpCodes.Call, ImportBridgeMethod(module, bridge, "RegisterAssemblies"));
            il.Emit(OpCodes.Ret);

            MethodDefinition localize = localization.Methods.Single(method => method.Name == "LoadLocalizations");
            MethodDefinition updatePlayers = localization.Methods.Single(method => method.Name == "UpdateLocalizationForPlayers");
            MethodDefinition localizationPayload = localization.Methods.Single(method => method.Name == "GetLocalization");
            MethodDefinition onRequest = localization.Methods.Single(method => method.Name == "OnGetDefaultOrPreferred");
            Instruction defaultRead = onRequest.Body.Instructions.Single(instruction =>
                Calls(instruction, "FivePD.Common.ConfigModels.GeneralConfig", "get_DefaultLanguage"));
            var defaultGetter = (MethodReference)defaultRead.Operand;
            var configGetter = (MethodReference)defaultRead.Previous.Operand;
            // A request without a saved preference now passes null to the shared resolver.
            foreach (Instruction instruction in new[] { defaultRead, defaultRead.Previous, defaultRead.Previous.Previous })
            {
                instruction.OpCode = OpCodes.Nop;
                instruction.Operand = null;
            }
            defaultRead.Previous.Previous.Previous.OpCode = OpCodes.Ldnull;

            // Route startup refreshes through the same language resolution as client requests and settings changes.
            Instruction cacheRead = updatePlayers.Body.Instructions.Single(instruction =>
                instruction.OpCode == OpCodes.Ldfld && ((FieldReference)instruction.Operand).Name == "_localizationCache");
            Instruction indexRead = updatePlayers.Body.Instructions.Single(instruction =>
            {
                var call = instruction.Operand as MethodReference;
                return call != null && call.Name == "get_Item" &&
                    call.DeclaringType.Name == "Dictionary`2";
            });
            cacheRead.OpCode = OpCodes.Nop;
            cacheRead.Operand = null;
            indexRead.OpCode = OpCodes.Call;
            indexRead.Operand = localizationPayload;

            il = ResetBody(localizationPayload);
            LoadInstanceField(il, localization, "_localizationCache");
            il.Emit(OpCodes.Ldarg_1);
            LoadInstanceField(il, localization, "_configService");
            Instruction noDefault = il.Create(OpCodes.Pop);
            Instruction selectPayload = il.Create(OpCodes.Call, ImportBridgeMethod(module, bridge, "GetLocalizationPayload"));
            il.Emit(OpCodes.Dup);
            il.Emit(OpCodes.Brfalse_S, noDefault);
            il.Emit(OpCodes.Callvirt, configGetter);
            il.Emit(OpCodes.Dup);
            il.Emit(OpCodes.Brfalse_S, noDefault);
            il.Emit(OpCodes.Callvirt, defaultGetter);
            il.Emit(OpCodes.Br_S, selectPayload);
            il.Append(noDefault);
            il.Emit(OpCodes.Ldnull);
            il.Append(selectPayload);
            il.Emit(OpCodes.Ret);

            il = ResetBody(localize);
            LoadInstanceField(il, localization, "_availableLocalizations");
            LoadInstanceField(il, localization, "_localizationCache");
            LoadInstanceField(il, localization, "_logger");
            il.Emit(OpCodes.Call, ImportBridgeMethod(module, bridge, "LoadLocalizations"));
            il.Emit(OpCodes.Ldarg_0);
            il.Emit(OpCodes.Call, updatePlayers);
            il.Emit(OpCodes.Ret);

            MethodDefinition validate = license.Methods.Single(method => method.Name == "ValidateEula");
            MethodReference makeTuple = validate.Body.Instructions
                .Where(instruction => instruction.OpCode == OpCodes.Newobj)
                .Select(instruction => (MethodReference)instruction.Operand)
                .First(method => method.DeclaringType.FullName == validate.ReturnType.FullName);
            il = ResetBody(validate);
            validate.Body.InitLocals = true;
            var message = new VariableDefinition(module.TypeSystem.String);
            validate.Body.Variables.Add(message);
            il.Emit(OpCodes.Ldloca, message);
            il.Emit(OpCodes.Call, ImportBridgeMethod(module, bridge, "ValidateEula"));
            il.Emit(OpCodes.Ldloc, message);
            il.Emit(OpCodes.Newobj, makeTuple);
            il.Emit(OpCodes.Ret);

            // Importing the bridge signatures temporarily adds an assembly
            // reference back to FivePD. Their type references are now local.
            AssemblyNameReference selfReference = module.AssemblyReferences.Single(
                reference => reference.Name == module.Assembly.Name.Name);
            module.AssemblyReferences.Remove(selfReference);
        }

        private static void FixDatabaseBootstrap(ModuleDefinition module, TypeDefinition bridge)
        {
            TypeDefinition column = module.GetType("FivePD.Server.Database.Sql.Migration.ColumnBuilder");
            MethodDefinition defaultValue = column.Methods.Single(method => method.Name == "Default");
            Instruction format = defaultValue.Body.Instructions.Single(instruction =>
            {
                MethodReference target = instruction.Operand as MethodReference;
                return target != null && target.FullName == "System.String System.Object::ToString()";
            });
            format.OpCode = OpCodes.Call;
            format.Operand = ImportBridgeMethod(module, bridge, "FormatSqlDefault");

            TypeDefinition handler = module.GetType("FivePD.Server.Database.DatabaseHandler");
            foreach (string phase in new[] { "EnsureDatabaseExists", "EnsureConnection", "EnsureSchema" })
            {
                MethodDefinition method = handler.Methods.Single(candidate => candidate.Name == phase);
                ExceptionHandler failure = method.Body.ExceptionHandlers.Single(entry =>
                    entry.HandlerType == ExceptionHandlerType.Catch &&
                    entry.CatchType.FullName == "System.Exception");
                RethrowInsteadOfCompleting(failure.HandlerEnd.Previous);
            }

            TypeDefinition migrations = module.GetType("FivePD.Server.Database.DatabaseMigrationManager");
            MethodDefinition apply = migrations.Methods.Single(method => method.Name == "ApplyMigrations");
            ExceptionHandler migrationFailure = apply.Body.ExceptionHandlers.Single(entry =>
                entry.HandlerType == ExceptionHandlerType.Catch &&
                entry.CatchType.FullName == "System.Exception");
            // MySQL DDL is not transactional. A failed initial migration
            // cannot safely tell a pre-existing table from one it just made.
            Instruction log = migrationFailure.HandlerStart;
            while (log != migrationFailure.HandlerEnd)
            {
                MethodReference target = log.Operand as MethodReference;
                if (target != null && target.DeclaringType.FullName == "Serilog.ILogger" &&
                    target.Name == "Fatal")
                {
                    break;
                }
                log = log.Next;
            }
            if (log == migrationFailure.HandlerEnd)
            {
                throw new InvalidOperationException("Migration failure log was not found.");
            }
            Instruction leave = migrationFailure.HandlerEnd.Previous;
            ILProcessor il = apply.Body.GetILProcessor();
            while (log.Next != leave)
            {
                il.Remove(log.Next);
            }
            RethrowInsteadOfCompleting(leave);
        }

        private static void FixCalloutDepartmentJoin(ModuleDefinition module)
        {
            TypeDefinition callbacks =
                module.GetType("FivePD.Server.Repositories.CalloutDetailsRepository/<>c");
            MethodDefinition buildJoin = callbacks.Methods.Single(method =>
                method.Name == "<GetAllWithDynamicRelated>b__10_0");

            Instruction projection = buildJoin.Body.Instructions.Single(instruction =>
                instruction.OpCode == OpCodes.Ldstr && (string)instruction.Operand == "cd.*");
            Instruction predicate = buildJoin.Body.Instructions.Single(instruction =>
                instruction.OpCode == OpCodes.Ldstr &&
                (string)instruction.Operand == "c.Id = cd.DepartmentId");
            Instruction split = buildJoin.Body.Instructions.Single(instruction =>
                instruction.OpCode == OpCodes.Ldstr && (string)instruction.Operand == "DepartmentId");

            // Start the related object at its first projected column so both keys are mapped.
            projection.Operand = "cd.CalloutDetailsId, cd.DepartmentId";
            predicate.Operand = "c.Id = cd.CalloutDetailsId";
            split.Operand = "CalloutDetailsId";
        }

        private static void RethrowInsteadOfCompleting(Instruction instruction)
        {
            if (instruction.OpCode != OpCodes.Leave && instruction.OpCode != OpCodes.Leave_S)
            {
                throw new InvalidOperationException("Expected a database phase to leave its catch block.");
            }
            instruction.OpCode = OpCodes.Rethrow;
            instruction.Operand = null;
        }

        private static void RedirectConfigFiles(ModuleDefinition module, TypeDefinition bridge)
        {
            TypeDefinition files = module.GetType("FivePD.Server.Services.FileHandlerService");
            MethodDefinition read = files.Methods.Single(method => method.Name == "InternalLoadFile");
            ILProcessor il = ResetBody(read);
            il.Emit(OpCodes.Ldarg_1);
            il.Emit(OpCodes.Call, ImportBridgeMethod(module, bridge, "ReadConfigFile"));
            il.Emit(OpCodes.Ret);

            MethodDefinition load = files.Methods.Single(method =>
                method.Name == "LoadFile" && method.HasGenericParameters);
            il = ResetBody(load);
            LoadInstanceField(il, files, "_cache");
            il.Emit(OpCodes.Ldarg_1);
            il.Emit(OpCodes.Ldarg_2);
            var loadTyped = new GenericInstanceMethod(
                ImportBridgeMethod(module, bridge, "LoadTypedConfig"));
            loadTyped.GenericArguments.Add(load.GenericParameters[0]);
            il.Emit(OpCodes.Call, loadTyped);
            il.Emit(OpCodes.Ret);

            TypeDefinition service = module.GetType("FivePD.Server.Services.ConfigService");
            MethodDefinition request = service.Methods.Single(method => method.Name == "OnGetConfig");
            il = request.Body.GetILProcessor();
            Instruction entry = request.Body.Instructions[0];
            il.InsertBefore(entry, il.Create(OpCodes.Ldarg_3));
            il.InsertBefore(entry, il.Create(OpCodes.Call,
                ImportBridgeMethod(module, bridge, "IsClientConfigPath")));
            il.InsertBefore(entry, il.Create(OpCodes.Brtrue_S, entry));
            il.InsertBefore(entry, il.Create(OpCodes.Ret));
        }

        private static ILProcessor ResetBody(MethodDefinition method)
        {
            method.Body = new MethodBody(method);
            return method.Body.GetILProcessor();
        }

        private static void LoadInstanceField(ILProcessor il, TypeDefinition type, string name)
        {
            il.Emit(OpCodes.Ldarg_0);
            il.Emit(OpCodes.Ldfld, type.Fields.Single(field => field.Name == name));
        }

        private static MethodReference ImportBridgeMethod(
            ModuleDefinition module, TypeDefinition bridge, string name)
        {
            MethodReference imported = module.ImportReference(
                bridge.Methods.Single(method => method.Name == name));
            // The bridge is compiled against the original FivePD assembly. Use
            // this module's own type for FivePD types in imported signatures.
            foreach (ParameterDefinition parameter in imported.Parameters)
            {
                parameter.ParameterType = BindLocalTypes(module, parameter.ParameterType);
            }
            imported.ReturnType = BindLocalTypes(module, imported.ReturnType);
            return imported;
        }

        private static TypeReference BindLocalTypes(ModuleDefinition module, TypeReference type)
        {
            GenericInstanceType instance = type as GenericInstanceType;
            if (instance != null)
            {
                for (int index = 0; index < instance.GenericArguments.Count; index++)
                {
                    instance.GenericArguments[index] = BindLocalTypes(module, instance.GenericArguments[index]);
                }
                return instance;
            }

            if (!type.IsGenericParameter && type.Scope.Name == module.Assembly.Name.Name)
            {
                return module.GetType(type.FullName);
            }
            return type;
        }

        private static void RedirectServerRuntimeDirectory(ModuleDefinition module)
        {
            TypeDefinition factory = module.GetType(
                "FivePD.Server.Database.DatabaseConnectionFactory");
            MethodDefinition loader = factory == null
                ? null
                : factory.Methods.FirstOrDefault(method =>
                    method.Name == "LoadSqliteDll");
            if (loader == null || !loader.HasBody)
            {
                throw new InvalidOperationException(
                    "DatabaseConnectionFactory.LoadSqliteDll was not found.");
            }

            int replacements = 0;
            foreach (Instruction instruction in loader.Body.Instructions)
            {
                if (instruction.OpCode == OpCodes.Ldstr &&
                    string.Equals(
                        instruction.Operand as string,
                        "FivePD.Server",
                        StringComparison.Ordinal))
                {
                    instruction.Operand = "FivePD.Server.Enhanced";
                    replacements++;
                }
            }

            if (replacements != 1)
            {
                throw new InvalidOperationException(
                    "Expected one FivePD.Server runtime directory use, found " +
                    replacements + ".");
            }
        }

        private static void ExposeEnhancedCompatibilityMembers(
            ModuleDefinition module)
        {
            MakeFieldPublic(
                module,
                "FivePD.Server.EntityWrappers.FPlayer",
                "CachedPlayers");
            MakeGetterPublic(
                module,
                "FivePD.Server.EntityWrappers.FPlayer",
                "UnitCallsign");
            MakeFieldPublic(
                module,
                "FivePD.Server.Services.UnitService",
                "_units");
            MakeFieldPublic(
                module,
                "FivePD.Server.Models.Unit",
                "_players");
            MakeFieldPublic(
                module,
                "FivePD.Server.Services.MarkerService",
                "_markers");
            MakeFieldPublic(
                module,
                "FivePD.Server.Services.SceneManagementService",
                "_speedZones");

            TypeDefinition zoneType = module.GetType(
                "FivePD.Server.Services.SceneManagementService/SpeedZoneWithPlayer");
            if (zoneType == null)
            {
                throw new InvalidOperationException(
                    "SceneManagementService.SpeedZoneWithPlayer was not found.");
            }

            zoneType.Attributes =
                (zoneType.Attributes & ~TypeAttributes.VisibilityMask) |
                TypeAttributes.NestedPublic;

            FieldDefinition zonePlayer = zoneType.Fields.FirstOrDefault(
                candidate => candidate.Name == "<Player>k__BackingField");
            if (zonePlayer == null)
            {
                throw new InvalidOperationException(
                    "SpeedZoneWithPlayer.Player backing field was not found.");
            }

            zonePlayer.Name = "EnhancedPlayer";
            zonePlayer.Attributes =
                (zonePlayer.Attributes & ~FieldAttributes.FieldAccessMask) |
                FieldAttributes.Public;
        }

        private static void MakeFieldPublic(
            ModuleDefinition module,
            string typeName,
            string fieldName)
        {
            TypeDefinition type = module.GetType(typeName);
            FieldDefinition field = type == null
                ? null
                : type.Fields.FirstOrDefault(candidate =>
                    candidate.Name == fieldName);
            if (field == null)
            {
                throw new InvalidOperationException(
                    typeName + "." + fieldName + " was not found.");
            }

            field.Attributes =
                (field.Attributes & ~FieldAttributes.FieldAccessMask) |
                FieldAttributes.Public;
        }

        private static void MakeGetterPublic(
            ModuleDefinition module,
            string typeName,
            string propertyName)
        {
            TypeDefinition type = module.GetType(typeName);
            PropertyDefinition property = type == null
                ? null
                : type.Properties.FirstOrDefault(candidate =>
                    candidate.Name == propertyName);
            if (property == null || property.GetMethod == null)
            {
                throw new InvalidOperationException(
                    typeName + "." + propertyName + " getter was not found.");
            }

            property.GetMethod.Attributes =
                (property.GetMethod.Attributes &
                    ~MethodAttributes.MemberAccessMask) |
                MethodAttributes.Public;
        }

        private static void RetargetAssemblyReference(
            ModuleDefinition module,
            string name,
            Version version)
        {
            AssemblyNameReference reference = module.AssemblyReferences
                .FirstOrDefault(candidate => candidate.Name == name);
            if (reference == null)
            {
                throw new InvalidOperationException(
                    "Assembly reference was not found: " + name);
            }

            reference.Version = version;
            reference.PublicKey = new byte[0];
            reference.PublicKeyToken = new byte[0];
            reference.Attributes &= ~AssemblyAttributes.PublicKey;
        }

        private static MethodReference FindMethodReference(
            ModuleDefinition module,
            string fullName)
        {
            foreach (TypeDefinition type in module.Types.SelectMany(AllTypes))
            {
                foreach (MethodDefinition method in type.Methods)
                {
                    if (!method.HasBody)
                    {
                        continue;
                    }

                    foreach (Instruction instruction in method.Body.Instructions)
                    {
                        MethodReference reference =
                            instruction.Operand as MethodReference;
                        if (reference != null && reference.FullName == fullName)
                        {
                            return reference;
                        }
                    }
                }
            }

            throw new InvalidOperationException(
                "Method reference was not found: " + fullName);
        }

        private static System.Collections.Generic.IEnumerable<TypeDefinition>
            AllTypes(TypeDefinition type)
        {
            yield return type;
            foreach (TypeDefinition nested in type.NestedTypes)
            {
                foreach (TypeDefinition descendant in AllTypes(nested))
                {
                    yield return descendant;
                }
            }
        }
    }
}
