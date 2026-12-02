using System;
using System.Linq;
using Mono.Cecil;
using Mono.Cecil.Cil;

namespace FivePD.EnhancedCompat.Build
{
    internal static partial class PatchFivePDServer
    {
        private static void FixStartupAndStorage(ModuleDefinition module, ModuleDefinition bridgeModule)
        {
            TypeDefinition storage = bridgeModule.GetType("FivePD.EnhancedCompat.IncidentStorage");
            PatchIncidentHistory(module, storage);
            PatchDatabaseFailureHandling(module, storage);
            PublishAssignedTrafficStopsOnly(module);
            StopBootstrapAfterShutdown(module);
            UseEnhancedResourceTicks(module);
        }

        private static void PatchIncidentHistory(ModuleDefinition module, TypeDefinition storage)
        {
            TypeDefinition repository = module.GetType("FivePD.Server.Repositories.IncidentHistoryRepository");
            MethodDefinition add = repository.Methods.Single(method => method.Name == "Add");
            var factory = (FieldReference)add.Body.Instructions.Single(instruction =>
                instruction.OpCode == OpCodes.Ldfld && ((FieldReference)instruction.Operand).Name == "DbConnectionFactory").Operand;
            ILProcessor il = ResetBody(add);
            il.Emit(OpCodes.Ldarg_0);
            il.Emit(OpCodes.Ldfld, factory);
            il.Emit(OpCodes.Ldarg_1);
            il.Emit(OpCodes.Call, ImportBridgeMethod(module, storage, "Save"));
            il.Emit(OpCodes.Ret);

            MethodDefinition attach = repository.Methods.Single(method => method.Name == "AttachUser");
            il = ResetBody(attach);
            il.Emit(OpCodes.Ldarg_0);
            il.Emit(OpCodes.Ldfld, factory);
            il.Emit(OpCodes.Ldarg_1);
            il.Emit(OpCodes.Ldarg_2);
            il.Emit(OpCodes.Call, ImportBridgeMethod(module, storage, "AttachUser"));
            il.Emit(OpCodes.Ret);
        }

        private static void PatchDatabaseFailureHandling(ModuleDefinition module, TypeDefinition storage)
        {
            TypeDefinition connection = module.GetType("FivePD.Server.Database.ResilientConnection");
            MethodDefinition unavailable = connection.Methods.Single(method => method.Name == "IsDatabaseUnavailable");
            Instruction[] mysqlChecks = MySqlChecks(unavailable);
            var mysql = (TypeReference)mysqlChecks[0].Operand;
            var innerException = (MethodReference)mysqlChecks[1].Previous.Operand;
            var number = new MethodReference("get_Number", module.TypeSystem.Int32, mysql) { HasThis = true };
            var sqlState = new MethodReference("get_SqlState", module.TypeSystem.String, mysql) { HasThis = true };

            // Both the connection wrapper and the UI error handler used to stop FivePD on every server SQL error.
            var isOutage = new MethodDefinition("IsMySqlOutage", MethodAttributes.Assembly | MethodAttributes.Static,
                module.TypeSystem.Boolean);
            isOutage.Parameters.Add(new ParameterDefinition(module.ImportReference(typeof(Exception))));
            connection.Methods.Add(isOutage);
            var error = new VariableDefinition(mysql);
            isOutage.Body.Variables.Add(error);
            isOutage.Body.InitLocals = true;
            ILProcessor il = isOutage.Body.GetILProcessor();
            Instruction inspect = il.Create(OpCodes.Ldloc, error);
            Instruction notMySql = il.Create(OpCodes.Ldc_I4_0);
            il.Emit(OpCodes.Ldarg_0);
            il.Emit(OpCodes.Brfalse_S, notMySql);
            il.Emit(OpCodes.Ldarg_0);
            il.Emit(OpCodes.Isinst, mysql);
            il.Emit(OpCodes.Stloc, error);
            il.Emit(OpCodes.Ldloc, error);
            il.Emit(OpCodes.Brtrue_S, inspect);
            il.Emit(OpCodes.Ldarg_0);
            il.Emit(OpCodes.Callvirt, innerException);
            il.Emit(OpCodes.Isinst, mysql);
            il.Emit(OpCodes.Stloc, error);
            il.Emit(OpCodes.Ldloc, error);
            il.Emit(OpCodes.Brfalse_S, notMySql);
            il.Append(inspect);
            il.Emit(OpCodes.Callvirt, number);
            il.Emit(OpCodes.Ldloc, error);
            il.Emit(OpCodes.Callvirt, sqlState);
            il.Emit(OpCodes.Call, ImportBridgeMethod(module, storage, "IsMySqlConnectionError"));
            il.Emit(OpCodes.Ret);
            il.Append(notMySql);
            il.Emit(OpCodes.Ret);

            RedirectMySqlTest(unavailable, mysqlChecks, isOutage);
            MethodDefinition lifecycle = module.GetType("FivePD.Server.LifecycleHandler").Methods.Single(method =>
                method.Name == "HandleError");
            RedirectMySqlTest(lifecycle, MySqlChecks(lifecycle), isOutage);
        }

        private static Instruction[] MySqlChecks(MethodDefinition method)
        {
            Instruction[] checks = method.Body.Instructions.Where(instruction => instruction.OpCode == OpCodes.Isinst &&
                ((TypeReference)instruction.Operand).FullName == "MySqlConnector.MySqlException").ToArray();
            if (checks.Length != 2 || method.Body.Instructions[1] != checks[0] ||
                !Calls(checks[1].Previous, "System.Exception", "get_InnerException"))
            {
                throw new InvalidOperationException("The FivePD database error handler layout changed.");
            }
            return checks;
        }

        private static void RedirectMySqlTest(MethodDefinition method, Instruction[] checks, MethodDefinition isOutage)
        {
            Instruction branch = checks[1].Next;
            if (branch.OpCode != OpCodes.Brtrue_S && branch.OpCode != OpCodes.Brfalse_S)
            {
                throw new InvalidOperationException("The FivePD database error handler branch layout changed.");
            }
            ILProcessor il = method.Body.GetILProcessor();
            Instruction call = il.Create(OpCodes.Call, isOutage);
            il.InsertBefore(branch, call);
            RemoveUntil(il, checks[0], call);
        }

        private static void PublishAssignedTrafficStopsOnly(ModuleDefinition module)
        {
            TypeDefinition stops = module.GetType("FivePD.Server.Services.TrafficStopServices.TrafficStopService");
            MethodDefinition generate = stops.Methods.Single(method => method.Name == "GenerateTrafficStop");
            Instruction readList = generate.Body.Instructions.Single(instruction =>
                Calls(instruction, "FivePD.Server.Interfaces.IInternalIncidentService", "get_InternalTrafficStops"));
            Instruction assign = generate.Body.Instructions.Single(instruction =>
                Calls(instruction, stops.FullName, "AssignUnitToTrafficStop"));
            if (assign.Next.OpCode != OpCodes.Pop || readList.Previous.OpCode != OpCodes.Castclass)
            {
                throw new InvalidOperationException("The FivePD traffic stop registration layout changed.");
            }

            Instruction publishStart = readList.Previous.Previous.Previous;
            Instruction afterAssign = assign.Next.Next;
            Instruction guard = assign.Next;
            ILProcessor il = generate.Body.GetILProcessor();
            for (Instruction current = assign.Previous.Previous.Previous; current != afterAssign;)
            {
                Instruction next = current.Next;
                il.Remove(current);
                il.InsertBefore(publishStart, current);
                current = next;
            }
            guard.OpCode = OpCodes.Brtrue_S;
            guard.Operand = publishStart;
            il.InsertBefore(publishStart, il.Create(OpCodes.Ldnull));
            il.InsertBefore(publishStart, il.Create(OpCodes.Ret));
        }

        private static void StopBootstrapAfterShutdown(ModuleDefinition module)
        {
            var bootstrap = module.GetType("FivePD.Server.Bootstrapper");
            MethodDefinition tick = bootstrap.Methods.Single(method => method.Name == "RunNextPhaseAsync");
            Instruction markStopped = tick.Body.Instructions.Single(instruction => instruction.OpCode == OpCodes.Ldsfld &&
                ((FieldReference)instruction.Operand).Name == "IsStopped");
            if (markStopped.Next.OpCode != OpCodes.Brtrue_S || !(markStopped.Next.Operand is Instruction))
            {
                throw new InvalidOperationException("The FivePD bootstrap shutdown layout changed.");
            }
            var il = tick.Body.GetILProcessor();
            Instruction first = tick.Body.Instructions.First();
            il.InsertBefore(first, il.Create(OpCodes.Ldsfld, (FieldReference)markStopped.Operand));
            il.InsertBefore(first, il.Create(OpCodes.Brtrue, (Instruction)markStopped.Next.Operand));
        }

        private static void UseEnhancedResourceTicks(ModuleDefinition module)
        {
            var queue = module.GetType("FivePD.Server.Services.ConcurrentTickQueueService");
            Instruction[] calls = queue.Methods.Where(method => method.HasBody).SelectMany(method => method.Body.Instructions)
                .Where(instruction => Calls(instruction, "CitizenFX.Core.Native.API", "ScheduleResourceTick")).ToArray();
            if (calls.Length != 3 || calls.Any(call => call.Previous.OpCode != OpCodes.Ldfld ||
                ((FieldReference)call.Previous.Operand).Name != "_resourceName" || call.Previous.Previous.OpCode != OpCodes.Ldarg_0))
            {
                throw new InvalidOperationException("The FivePD tick queue layout changed.");
            }
            // The main Enhanced server tick already drains this queue.
            foreach (Instruction call in calls)
            {
                foreach (Instruction instruction in new[] { call, call.Previous, call.Previous.Previous })
                {
                    instruction.OpCode = OpCodes.Nop;
                    instruction.Operand = null;
                }
            }
        }
    }
}
