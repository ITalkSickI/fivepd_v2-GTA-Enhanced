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
            FixStartupAndStorage(module, bridgeModule);
            FixFeedback(module, bridge);
            FixGameplayServer(module, bridge);
            FixMenuListOptions(module);
            FixDepartmentAreaPoints(module, bridge);
            module.AssemblyReferences.Remove(
                module.AssemblyReferences.Single(reference => reference.Name == "Microsoft.CSharp"));
        }

        private static void FixMenuListOptions(ModuleDefinition module)
        {
            // Enhanced's reflection path could read Options but could not invoke
            // its private setter. Set this particular typed property directly.
            TypeDefinition list = module.GetType("FivePD.Server.UIModels.MenuModels.MenuListItem");
            MethodDefinition setOptions = list.Methods.Single(method => method.Name == "set_Options");
            setOptions.IsAssembly = true;
            var optionsType = setOptions.Parameters[0].ParameterType;
            MethodDefinition update = module.GetType("FivePD.Server.Services.MenuService").Methods.Single(method => method.Name == "SetValueOfProperty");
            MethodReference getName = update.Body.Instructions.Select(instruction => instruction.Operand as MethodReference)
                .FirstOrDefault(method => method != null && method.Name == "get_Name" && method.DeclaringType.FullName == "System.Reflection.MemberInfo");
            if (getName == null)
            {
                TypeDefinition menus = update.DeclaringType;
                getName = AllTypes(menus).SelectMany(type => type.Methods).Where(method => method.HasBody)
                    .SelectMany(method => method.Body.Instructions).Select(instruction => instruction.Operand as MethodReference)
                    .First(method => method != null && method.Name == "get_Name" && method.DeclaringType.FullName == "System.Reflection.MemberInfo");
            }
            var equal = new MethodReference("op_Equality", module.TypeSystem.Boolean, module.TypeSystem.String);
            equal.Parameters.Add(new ParameterDefinition(module.TypeSystem.String));
            equal.Parameters.Add(new ParameterDefinition(module.TypeSystem.String));
            ILProcessor il = update.Body.GetILProcessor();
            Instruction existing = update.Body.Instructions.First();
            // Fall through into the existing try block; an IL branch may not jump into it.
            Instruction fallback = il.Create(OpCodes.Nop);
            Instruction[] direct = {
                il.Create(OpCodes.Ldarg_2), il.Create(OpCodes.Isinst, list), il.Create(OpCodes.Brfalse, fallback),
                il.Create(OpCodes.Ldarg_3), il.Create(OpCodes.Isinst, optionsType), il.Create(OpCodes.Brfalse, fallback),
                il.Create(OpCodes.Ldarg_1), il.Create(OpCodes.Brfalse, fallback),
                il.Create(OpCodes.Ldarg_1), il.Create(OpCodes.Callvirt, getName), il.Create(OpCodes.Ldstr, "Options"),
                il.Create(OpCodes.Call, equal), il.Create(OpCodes.Brfalse, fallback),
                il.Create(OpCodes.Ldarg_2), il.Create(OpCodes.Castclass, list),
                il.Create(OpCodes.Ldarg_3), il.Create(OpCodes.Castclass, optionsType),
                il.Create(OpCodes.Call, setOptions), il.Create(OpCodes.Ret), fallback
            };
            foreach (Instruction instruction in direct) { il.InsertBefore(existing, instruction); }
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
            TypeDefinition observable = module.GetType("FivePD.Common.Models.FStateBagObservable`1");
            MethodReference setter = ImportBridgeMethod(module, bridge, "SetReplicatedState");
            MethodReference initializer = ImportBridgeMethod(module, bridge, "InitializeReplicatedState");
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
                    instruction.Operand = method.DeclaringType == observable && method.IsConstructor ? initializer : setter;
                }
            }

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

        private static void FixGameplayServer(ModuleDefinition module, TypeDefinition bridge)
        {
            TypeDefinition interaction = module.GetType("FivePD.Server.Services.InteractionService");
            MethodDefinition traffic = interaction.Methods.Single(method => method.Name == "OnVehicleAlerted");
            ILProcessor il = ResetBody(traffic);
            il.Emit(OpCodes.Ldarg_1);
            il.Emit(OpCodes.Ldarg_2);
            foreach (string field in new[] { "_pedStorageService", "_vehicleStorageService", "_trafficStopService", "_pedBehaviorService" })
            {
                il.Emit(OpCodes.Ldarg_0);
                il.Emit(OpCodes.Ldfld, interaction.Fields.Single(item => item.Name == field));
            }
            il.Emit(OpCodes.Call, ImportBridgeMethod(module, bridge, "HandleVehicleAlert"));
            il.Emit(OpCodes.Ret);

            // These deprecated calls are not needed for a nearby interaction and can abort NPC AI on Enhanced.
            TypeDefinition behavior = module.GetType("FivePD.Server.Services.PedBehaviorService");
            Instruction[] culling = AllTypes(behavior).SelectMany(type => type.Methods).Where(method => method.HasBody)
                .SelectMany(method => method.Body.Instructions).Where(instruction =>
                    Calls(instruction, "CitizenFX.Core.Native.API", "SetEntityDistanceCullingRadius")).ToArray();
            if (culling.Length != 2)
            {
                throw new InvalidOperationException("The FivePD ped culling layout changed.");
            }
            foreach (Instruction call in culling)
            {
                Instruction load = call.Previous.Previous.Previous.Previous;
                int count = load.OpCode == OpCodes.Ldfld ? 6 : 5;
                if (call.Previous.OpCode != OpCodes.Ldc_R4 ||
                    !Calls(call.Previous.Previous, "CitizenFX.Core.PoolObject", "get_Handle"))
                {
                    throw new InvalidOperationException("The FivePD ped culling arguments changed.");
                }
                Instruction current = call;
                for (int i = 0; i < count; i++)
                {
                    current.OpCode = OpCodes.Nop;
                    current.Operand = null;
                    current = current.Previous;
                }
            }

            TypeDefinition entity = module.GetType("FivePD.Server.Services.EntityService");
            MethodDefinition target = entity.NestedTypes.Single(type =>
                type.Name.StartsWith("<GetClosestEntityToPlayerAsync>d__", StringComparison.Ordinal))
                .Methods.Single(method => method.Name == "MoveNext");
            foreach (Instruction call in target.Body.Instructions.Where(instruction => Calls(instruction, "System.Int32", "Parse")))
            {
                call.Operand = ImportBridgeMethod(module, bridge, "ParseNetworkId");
            }
            Instruction sentinel = target.Body.Instructions.Single(instruction =>
                instruction.OpCode == OpCodes.Ldstr && (string)instruction.Operand == "-1");
            sentinel.Next.Operand = ImportBridgeMethod(module, bridge, "InvalidNetworkId");

            RedirectEntityDataGuard(module, bridge, "PedService", "GeneratePed", "HasPedData");
            RedirectEntityDataGuard(module, bridge, "VehicleService", "GenerateVehicle", "HasVehicleData");

            // The first connection phase only asks for the server status. The second runs after the
            // client has installed its marker and location handlers and is ready to consume the snapshot.
            TypeDefinition locations = module.GetType("FivePD.Server.Services.LocationService");
            MethodDefinition locationInit = locations.Methods.Single(method => method.Name.EndsWith(".OnInit", StringComparison.Ordinal));
            MethodDefinition onConnect = locations.Methods.Single(method => method.Name == "OnPlayerConnected");
            onConnect.Parameters.Add(new ParameterDefinition("bootstrapProbe", ParameterAttributes.None, module.TypeSystem.Boolean));
            var oldDelegate = (MethodReference)locationInit.Body.Instructions.Single(instruction =>
                instruction.OpCode == OpCodes.Ldftn && instruction.Operand == onConnect).Next.Operand;
            var connectionAction = new GenericInstanceType(module.ImportReference(typeof(Action<,>)));
            connectionAction.GenericArguments.Add(onConnect.Parameters[0].ParameterType);
            connectionAction.GenericArguments.Add(module.TypeSystem.Boolean);
            var newDelegate = new MethodReference(".ctor", module.TypeSystem.Void, connectionAction) { HasThis = true };
            foreach (ParameterDefinition parameter in oldDelegate.Parameters)
            {
                newDelegate.Parameters.Add(new ParameterDefinition(parameter.ParameterType));
            }
            locationInit.Body.Instructions.Single(instruction =>
                instruction.OpCode == OpCodes.Ldftn && instruction.Operand == onConnect).Next.Operand = newDelegate;
            ILProcessor connectionIl = onConnect.Body.GetILProcessor();
            Instruction first = onConnect.Body.Instructions.First();
            connectionIl.InsertBefore(first, connectionIl.Create(OpCodes.Ldarg_2));
            connectionIl.InsertBefore(first, connectionIl.Create(OpCodes.Brtrue_S, onConnect.Body.Instructions.Last()));
            Instruction cached = locationInit.Body.Instructions.Single(instruction =>
                instruction.OpCode == OpCodes.Stfld && ((FieldReference)instruction.Operand).Name == "_cachedLocations");
            locationInit.Body.ExceptionHandlers.Clear();
            RemoveUntil(locationInit.Body.GetILProcessor(), cached.Next, locationInit.Body.Instructions.Last());
        }

        private static void RedirectEntityDataGuard(ModuleDefinition module, TypeDefinition bridge,
            string service, string generator, string guard)
        {
            TypeDefinition type = module.GetType("FivePD.Server.Services." + service);
            MethodDefinition generate = type.Methods.Single(method => method.Name == generator);
            Instruction has = generate.Body.Instructions.Single(instruction =>
            {
                var call = instruction.Operand as MethodReference;
                return call != null && call.Name == "ContainsKey" &&
                    call.DeclaringType.Name == "ConcurrentDictionary`2";
            });
            has.OpCode = OpCodes.Call;
            has.Operand = ImportBridgeMethod(module, bridge, guard);
        }

        private static void FixDepartmentAreaPoints(ModuleDefinition module, TypeDefinition bridge)
        {
            const string departmentType = "FivePD.Server.Services.DepartmentService";
            TypeDefinition type = module.GetType(departmentType);
            MethodDefinition update = type.Methods.Single(method => method.Name == "UpdateAreasUI");
            const string areaType = "FivePD.Server.Models.Requests.UpdateDepartmentAreasRequest/Area";
            const string pointType = "FivePD.Server.Models.DepartmentAreaCoordinate";
            Instruction areaId = update.Body.Instructions.First(instruction => Calls(instruction, areaType, "get_DepartmentId"));
            Instruction pointId = update.Body.Instructions.Single(instruction => Calls(instruction, pointType, "get_DepartmentId"));
            Instruction loadArea = areaId.Previous;
            Instruction readPoint = pointId.Previous;
            if (loadArea.OpCode != OpCodes.Ldloca_S || readPoint.OpCode != OpCodes.Ldfld)
            {
                throw new InvalidOperationException("The FivePD department area layout changed.");
            }
            // New points only carry X, Y and Id; the department id belongs to the enclosing area.
            readPoint.Previous.OpCode = OpCodes.Ldloca;
            readPoint.Previous.Operand = loadArea.Operand;
            readPoint.OpCode = OpCodes.Call;
            readPoint.Operand = areaId.Operand;
            pointId.OpCode = OpCodes.Call;
            pointId.Operand = ImportBridgeMethod(module, bridge, "AreaDepartmentId");

            Instruction findPoint = update.Body.Instructions.Single(instruction =>
                instruction.Operand is MethodReference && ((MethodReference)instruction.Operand).Name == "FindById");
            Instruction storePoint = findPoint.Next;
            var il = update.Body.GetILProcessor();
            il.InsertBefore(storePoint, il.Create(OpCodes.Ldloca, (VariableDefinition)loadArea.Operand));
            il.InsertBefore(storePoint, il.Create(OpCodes.Call, (MethodReference)areaId.Operand));
            il.InsertBefore(storePoint, il.Create(OpCodes.Call, ImportBridgeMethod(module, bridge, "InDepartmentArea")));

            // Added instructions may push an existing short branch outside its signed-byte range.
            foreach (Instruction instruction in update.Body.Instructions)
            {
                switch (instruction.OpCode.Code)
                {
                    case Code.Br_S: instruction.OpCode = OpCodes.Br; break;
                    case Code.Brfalse_S: instruction.OpCode = OpCodes.Brfalse; break;
                    case Code.Brtrue_S: instruction.OpCode = OpCodes.Brtrue; break;
                    case Code.Bne_Un_S: instruction.OpCode = OpCodes.Bne_Un; break;
                    case Code.Beq_S: instruction.OpCode = OpCodes.Beq; break;
                    case Code.Leave_S: instruction.OpCode = OpCodes.Leave; break;
                }
                if (instruction.OpCode.OperandType == OperandType.ShortInlineBrTarget)
                {
                    throw new InvalidOperationException("Unsupported short branch in department area patch.");
                }
            }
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
            if (clearArea.Parameters.Count != 2 || !clearArea.Parameters[1].HasConstant ||
                !(clearArea.Parameters[1].Constant is float))
            {
                throw new InvalidOperationException("The FivePD ClearArea signature changed.");
            }
            ILProcessor il = ResetBody(spawn);
            Instruction create = il.Create(OpCodes.Ldarg_1);
            il.Emit(OpCodes.Ldarg_S, spawn.Parameters[3]);
            il.Emit(OpCodes.Brfalse_S, create);
            il.Emit(OpCodes.Ldarg_0);
            il.Emit(OpCodes.Ldarg_2);
            // Optional arguments are filled in by the caller, including for rewritten IL.
            il.Emit(OpCodes.Ldc_R4, (float)clearArea.Parameters[1].Constant);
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

            // Do not embed an upstream feedback credential in a redistributed build.
            Instruction webhook = send.Body.Instructions.Single(instruction => instruction.OpCode == OpCodes.Ldstr &&
                ((string)instruction.Operand).StartsWith("https://discord.com/api/webhooks/", StringComparison.Ordinal));
            webhook.OpCode = OpCodes.Call;
            webhook.Operand = ImportBridgeMethod(module, bridge, "GetFeedbackWebhook");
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
