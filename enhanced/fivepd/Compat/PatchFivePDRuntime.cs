using System;
using System.Linq;
using Mono.Cecil;
using Mono.Cecil.Cil;

namespace FivePD.EnhancedCompat.Build
{
    internal static partial class PatchFivePDServer
    {
        private static void FixServerCompatibility(ModuleDefinition module, ModuleDefinition bridgeModule)
        {
            TypeDefinition bridge = bridgeModule.GetType("FivePD.EnhancedCompat.ResourceFiles");
            TypeDefinition values = bridgeModule.GetType("FivePD.EnhancedCompat.CompatibilityValues");
            FixLocalizationLookup(module, values);
            FixServerStateObservables(module, bridge, values);
            UseDictionaryEventPayloads(module);
            NormalizeNetworkReplyArguments(module);
            FixBuiltInReportRegistration(module, bridge);
            FixDismissCallout(module, bridge);
            FixEntityCleanup(module, bridge);
            FixVehicleSpawning(module, bridgeModule);
            FixFeedback(module, bridge);
            module.AssemblyReferences.Remove(
                module.AssemblyReferences.Single(reference => reference.Name == "Microsoft.CSharp"));
        }

        private static void FixLocalizationLookup(ModuleDefinition module, TypeDefinition values)
        {
            TypeDefinition localization = module.GetType("FivePD.Common.Extensions.DynamicExtensions");
            ILProcessor il = ResetBody(localization.Methods.Single(method => method.Name == "GetValueByPath"));
            il.Emit(OpCodes.Ldarg_0);
            il.Emit(OpCodes.Ldarg_1);
            il.Emit(OpCodes.Call, ImportBridgeMethod(module, values, "ReadLocalization"));
            il.Emit(OpCodes.Ret);
        }

        private static void FixServerStateObservables(ModuleDefinition module, TypeDefinition bridge, TypeDefinition values)
        {
            MethodReference setter = ImportBridgeMethod(module, bridge, "SetReplicatedState");
            foreach (MethodDefinition method in module.Types.SelectMany(AllTypes).SelectMany(type => type.Methods))
            {
                if (!method.HasBody)
                {
                    continue;
                }
                foreach (Instruction instruction in method.Body.Instructions.Where(instruction =>
                    Calls(instruction, "CitizenFX.Core.StateBag", "set_Item")))
                {
                    instruction.OpCode = OpCodes.Call;
                    instruction.Operand = setter;
                }
            }

            TypeDefinition observable = module.GetType("FivePD.Common.Models.FStateBagObservable`1");
            MethodDefinition getter = observable.Methods.Single(method => method.Name == "get_Value");
            FieldReference state = getter.Body.Instructions.Select(instruction => instruction.Operand as FieldReference)
                .First(field => field != null && field.Name == "_stateBag");
            FieldReference key = getter.Body.Instructions.Select(instruction => instruction.Operand as FieldReference)
                .First(field => field != null && field.Name == "_key");
            TypeReference valueType = observable.GenericParameters.Single();
            ILProcessor il = ResetBody(getter);
            var fallback = new VariableDefinition(valueType);
            getter.Body.Variables.Add(fallback);
            getter.Body.InitLocals = true;
            il.Emit(OpCodes.Ldarg_0);
            il.Emit(OpCodes.Ldfld, state);
            il.Emit(OpCodes.Ldarg_0);
            il.Emit(OpCodes.Ldfld, key);
            il.Emit(OpCodes.Ldloc, fallback);
            il.Emit(OpCodes.Call, CloseClientMethod(ImportBridgeMethod(module, values, "ReadState"), valueType));
            il.Emit(OpCodes.Ret);
        }

        private static void FixDismissCallout(ModuleDefinition module, TypeDefinition bridge)
        {
            TypeDefinition manager = module.GetType("FivePD.Server.Services.Callouts.CalloutManagerService");
            MethodDefinition dismiss = manager.Methods.Single(method => method.Name == "OnCalloutDismissed");
            Instruction convert = dismiss.Body.Instructions.Single(instruction =>
                Calls(instruction, "FivePD.Server.Extensions.Converter", "ConvertTo"));
            Instruction getId = dismiss.Body.Instructions.Single(instruction =>
                Calls(instruction, "FivePD.Server.Models.Requests.StringIdRequest", "get_Id"));
            convert.Operand = ImportBridgeMethod(module, bridge, "ReadRequestId");
            RemoveUntil(dismiss.Body.GetILProcessor(), convert.Next, getId.Next);
        }

        private static void NormalizeNetworkReplyArguments(ModuleDefinition module)
        {
            TypeDefinition network = module.GetType("FivePD.Server.Services.NetworkEventService");
            MethodDefinition send = network.Methods.Single(method => method.Name == "TriggerEvent");
            Instruction forward = send.Body.Instructions.Single(instruction =>
                Calls(instruction, "CitizenFX.Core.Player", "TriggerEvent"));
            MethodReference empty = module.ImportReference(typeof(Array).GetMethod("Empty"));
            var emptyObjects = new GenericInstanceMethod(empty);
            emptyObjects.GenericArguments.Add(module.TypeSystem.Object);

            // MessagePack nil would reach Enhanced's event binder as a null argument array.
            ILProcessor il = send.Body.GetILProcessor();
            il.InsertBefore(forward, il.Create(OpCodes.Dup));
            il.InsertBefore(forward, il.Create(OpCodes.Brtrue_S, forward));
            il.InsertBefore(forward, il.Create(OpCodes.Pop));
            il.InsertBefore(forward, il.Create(OpCodes.Call, emptyObjects));
        }

        private static void FixBuiltInReportRegistration(ModuleDefinition module, TypeDefinition bridge)
        {
            TypeDefinition reports = module.GetType("FivePD.Server.Services.VariableData.VariableDataService");
            TypeDefinition baseService = module.GetType(
                "FivePD.Server.Interfaces.VariableData.VariableDataBaseService`1");
            MethodDefinition initialize = baseService.Methods.Single(method => method.Name.EndsWith(".OnInit",
                StringComparison.Ordinal));
            Instruction registerFromService = initialize.Body.Instructions.Single(instruction =>
                Calls(instruction, "FivePD.Server.Interfaces.VariableData.IVariableDataService", "RegisterSetAttributes"));
            MethodReference registerInterface = ((GenericInstanceMethod)registerFromService.Operand).ElementMethod;
            MethodDefinition registration = reports.Methods.Single(method => method.Name == "RegisterSetAttributes");
            MethodDefinition findOwner = reports.Methods.Single(method => method.Name == "GetExecutingAssemblyName");
            TypeReference attributes = registration.Parameters[0].ParameterType;
            TypeReference setConstraint = registration.GenericParameters[0].Constraints.Single().ConstraintType;

            var originalApi = new MethodDefinition(registration.Name, registration.Attributes, module.TypeSystem.Void);
            var apiSet = new GenericParameter("TS", originalApi);
            apiSet.Constraints.Add(new GenericParameterConstraint(setConstraint));
            originalApi.GenericParameters.Add(apiSet);
            originalApi.Parameters.Add(new ParameterDefinition("attributes", ParameterAttributes.None, attributes));
            reports.Methods.Add(originalApi);

            // Keep the existing registration body and its generic parameters. Its trusted caller supplies the owner.
            registration.Name = "RegisterSetAttributesForOwner";
            registration.Attributes = MethodAttributes.Private | MethodAttributes.HideBySig;
            registration.Parameters.Add(new ParameterDefinition("owner", ParameterAttributes.None, module.TypeSystem.String));
            Instruction resolveOwner = registration.Body.Instructions.Single(instruction => instruction.Operand == findOwner ||
                Calls(instruction, reports.FullName, findOwner.Name));
            if (resolveOwner.Previous.OpCode != OpCodes.Ldarg_0)
            {
                throw new InvalidOperationException("The FivePD report registration layout changed.");
            }
            resolveOwner.Previous.OpCode = OpCodes.Ldarg_2;
            resolveOwner.OpCode = OpCodes.Nop;
            resolveOwner.Operand = null;

            ILProcessor il = originalApi.Body.GetILProcessor();
            il.Emit(OpCodes.Ldarg_0);
            il.Emit(OpCodes.Ldarg_1);
            il.Emit(OpCodes.Ldarg_0);
            il.Emit(OpCodes.Call, findOwner);
            il.Emit(OpCodes.Call, CloseClientMethod(registration, apiSet));
            il.Emit(OpCodes.Ret);

            var fromService = new MethodDefinition("RegisterSetAttributesFromService",
                MethodAttributes.Assembly | MethodAttributes.Static | MethodAttributes.HideBySig, module.TypeSystem.Void);
            var serviceSet = new GenericParameter("TS", fromService);
            serviceSet.Constraints.Add(new GenericParameterConstraint(setConstraint));
            fromService.GenericParameters.Add(serviceSet);
            fromService.Parameters.Add(new ParameterDefinition("service", ParameterAttributes.None, registerInterface.DeclaringType));
            fromService.Parameters.Add(new ParameterDefinition("attributes", ParameterAttributes.None, attributes));
            fromService.Parameters.Add(new ParameterDefinition("owner", ParameterAttributes.None, module.TypeSystem.Object));
            reports.Methods.Add(fromService);

            il = fromService.Body.GetILProcessor();
            fromService.Body.InitLocals = true;
            var builtIn = new VariableDefinition(reports);
            fromService.Body.Variables.Add(builtIn);
            Instruction addon = il.Create(OpCodes.Ldarg_0);
            il.Emit(OpCodes.Ldarg_0);
            il.Emit(OpCodes.Isinst, reports);
            il.Emit(OpCodes.Stloc_0);
            il.Emit(OpCodes.Ldloc_0);
            il.Emit(OpCodes.Brfalse_S, addon);
            il.Emit(OpCodes.Ldarg_2);
            il.Emit(OpCodes.Call, ImportBridgeMethod(module, bridge, "IsBuiltInReportService"));
            il.Emit(OpCodes.Brfalse_S, addon);
            il.Emit(OpCodes.Ldloc_0);
            il.Emit(OpCodes.Ldarg_1);
            il.Emit(OpCodes.Ldstr, "FivePD");
            il.Emit(OpCodes.Call, CloseClientMethod(registration, serviceSet));
            il.Emit(OpCodes.Ret);
            il.Append(addon);
            il.Emit(OpCodes.Ldarg_1);
            il.Emit(OpCodes.Callvirt, CloseClientMethod(registerInterface, serviceSet));
            il.Emit(OpCodes.Ret);

            il = initialize.Body.GetILProcessor();
            il.InsertBefore(registerFromService, il.Create(OpCodes.Ldarg_0));
            registerFromService.OpCode = OpCodes.Call;
            registerFromService.Operand = CloseClientMethod(fromService, baseService.GenericParameters.Single());
        }

        private static void FixEntityCleanup(ModuleDefinition module, TypeDefinition bridge)
        {
            TypeDefinition tools = module.GetType("FivePD.Server.Services.DevToolsService");
            MethodReference deleteEntities = ImportBridgeMethod(module, bridge, "DeleteEntities");
            foreach (string group in new[] { "Peds", "Vehicles", "Props" })
            {
                MethodDefinition method = tools.Methods.Single(candidate => candidate.Name == "Delete" + group);
                string nativeGroup = group == "Props" ? "Objects" : group;
                var getEntities = (MethodReference)method.Body.Instructions.Single(instruction =>
                    Calls(instruction, "CitizenFX.Core.Native.API", "GetAll" + nativeGroup)).Operand;
                ILProcessor il = ResetBody(method);
                il.Emit(OpCodes.Call, getEntities);
                il.Emit(OpCodes.Call, deleteEntities);
                il.Emit(OpCodes.Ret);
            }
        }

        private static void FixVehicleSpawning(ModuleDefinition module, ModuleDefinition bridgeModule)
        {
            TypeDefinition bridge = bridgeModule.GetType("FivePD.EnhancedCompat.VehicleSpawner");
            TypeDefinition entityService = module.GetType("FivePD.Server.Services.EntityService");
            MethodDefinition spawn = entityService.Methods.Single(method => method.Name == "SpawnVehicleAsync");
            MethodDefinition clearArea = entityService.Methods.Single(method => method.Name == "ClearArea");
            ILProcessor il = ResetBody(spawn);
            Instruction create = il.Create(OpCodes.Ldarg_1);
            il.Emit(OpCodes.Ldarg_S, spawn.Parameters[3]);
            il.Emit(OpCodes.Brfalse_S, create);
            il.Emit(OpCodes.Ldarg_0);
            il.Emit(OpCodes.Ldarg_2);
            il.Emit(OpCodes.Call, clearArea);
            il.Append(create);
            il.Emit(OpCodes.Ldarg_2);
            il.Emit(OpCodes.Ldarg_3);
            il.Emit(OpCodes.Call, ImportBridgeMethod(module, bridge, "SpawnVehicle"));
            il.Emit(OpCodes.Ret);

            TypeDefinition menu = module.GetType("FivePD.Server.UIModels.VehicleSelectorMenu");
            MethodDefinition select = menu.Methods.Single(method =>
                method.Name.StartsWith("<CreateItems>b__", StringComparison.Ordinal) &&
                method.Parameters.Count == 2 && method.Parameters[0].ParameterType.Name == "FPlayer");
            il = ResetBody(select);
            il.Emit(OpCodes.Ldarg_0);
            LoadInstanceField(il, menu, "_gameNotificationService");
            LoadInstanceField(il, menu, "_entityService");
            LoadInstanceField(il, menu, "_eventService");
            LoadInstanceField(il, menu, "_vehicleConfigService");
            il.Emit(OpCodes.Ldarg_1);
            il.Emit(OpCodes.Ldarg_2);
            il.Emit(OpCodes.Call, ImportBridgeMethod(module, bridge, "SpawnFromMenu"));
            il.Emit(OpCodes.Ret);
        }

        private static void FixFeedback(ModuleDefinition module, TypeDefinition bridge)
        {
            TypeDefinition handler = module.GetType("FivePD.Server.FeedbackHandler");
            MethodDefinition send = handler.NestedTypes.Single(type => type.Name.StartsWith("<SendFeedback>d__",
                StringComparison.Ordinal)).Methods.Single(method => method.Name == "MoveNext");
            ILProcessor il = send.Body.GetILProcessor();
            Instruction options = send.Body.Instructions.Single(instruction =>
                Calls(instruction, "System.Net.Http.HttpClientHandler", ".ctor"));
            Instruction client = send.Body.Instructions.Single(instruction =>
                Calls(instruction, "System.Net.Http.HttpClient", ".ctor"));
            // Use the ordinary TLS certificate validation of HttpClient.
            var constructor = new MethodReference(".ctor", module.TypeSystem.Void,
                ((MethodReference)client.Operand).DeclaringType) { HasThis = true };
            options.Operand = constructor;
            RemoveUntil(il, options.Next, client.Next);

            Instruction deserialize = send.Body.Instructions.Single(instruction =>
                Calls(instruction, "Newtonsoft.Json.JsonConvert", "DeserializeObject"));
            Instruction buildPayload = send.Body.Instructions.Single(instruction =>
            {
                var call = instruction.Operand as MethodReference;
                return instruction.OpCode == OpCodes.Newobj && call != null &&
                    call.DeclaringType.Name.StartsWith("<>f__AnonymousType", StringComparison.Ordinal);
            });
            deserialize.Operand = ImportBridgeMethod(module, bridge, "FormatFeedback");
            RemoveUntil(il, deserialize.Next, buildPayload);

            Instruction endpoint = send.Body.Instructions.Single(instruction =>
                instruction.OpCode == OpCodes.Ldstr && ((string)instruction.Operand).StartsWith(
                    "https://discord.com/api/webhooks/", StringComparison.Ordinal));
            endpoint.OpCode = OpCodes.Call;
            endpoint.Operand = ImportBridgeMethod(module, bridge, "GetFeedbackWebhook");
        }

        private static bool Calls(Instruction instruction, string type, string name)
        {
            var reference = instruction.Operand as MethodReference;
            return reference != null && reference.Name == name && reference.DeclaringType.FullName == type;
        }

        private static void RemoveUntil(ILProcessor il, Instruction first, Instruction stop)
        {
            for (Instruction current = first; current != stop;)
            {
                Instruction next = current.Next;
                il.Remove(current);
                current = next;
            }
        }
    }
}
