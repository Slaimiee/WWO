class WolvesvilleLegacyIni {
    static LoadActions(state) {
        if state.macro.manager.studio && EnvGet("WOLVESVILLE_STUDIO_JSON") = "1" {
            state.hasConfig := true
            return
        }
        path := state.rules.path
        count := IniRead(path, "Groups", "Count", "")
        state.hasConfig := count != ""
        state.phaseRegion := IniRead(path, "Groups", "PhaseRegion", "phase")
        state.timeRegion := IniRead(path, "Groups", "TimeRegion", "timer")
        state.macro.interval := Integer(IniRead(path, "Groups", "Interval", "450"))
        state.macro.tolerance := Integer(IniRead(path, "Groups", "Tolerance", "8"))
        state.macro.background := IniRead(path, "Groups", "Background", "0") = "1"
        state.tx.Load(path)
        state.groups := []
        legacy := IniRead(path, "Transmit", "Count", "") = ""
        if !state.hasConfig {
            for pair in [["In-match", ""], ["Xạ thủ", "Gunner | Xạ thủ"],
                ["Mục sư", "Priest | Mục sư | Linh mục"], ["Sói", "Werewolf | Sói | Ma sói"]]
                state.LoadGroup(pair[1], 1, "", "", 1, pair[2], "role")
            return
        }
        roleRegion := IniRead(path, "Groups", "RoleRegion", "role")
        Loop Min(100, Max(0, Integer(count))) {
            section := "Group" A_Index
            roles := legacy ? IniRead(path, section, "Roles", "") : ""
            state.LoadGroup(IniRead(path, section, "Name", section),
                Integer(IniRead(path, section, "Enabled", "1")), IniRead(path, section, "Parent", ""),
                IniRead(path, section, "Receives", IniRead(path, section, "Gate", "")),
                Integer(IniRead(path, section, "ReceiveMode", "1")), roles, roleRegion,
                Integer(IniRead(path, section, "RoomStage", "0")))
        }
    }

    static LoadRules(state) {
        if state.macro.manager.studio && EnvGet("WOLVESVILLE_STUDIO_JSON") = "1"
            return
        if !FileExist(state.path)
            return
        Loop Parse IniRead(state.path, "Regions", , ""), Chr(10), Chr(13) {
            pair := StrSplit(A_LoopField, "=", , 2)
            if pair.Length != 2 || !RegExMatch(pair[2], "^(\d+,){5}\d+$")
                continue
            values := StrSplit(pair[2], ",")
            state.regions[pair[1]] := {x: Integer(values[1]), y: Integer(values[2]),
                w: Integer(values[3]), h: Integer(values[4]), clientW: Integer(values[5]), clientH: Integer(values[6])}
        }
        Loop Min(100, Integer(IniRead(state.path, "Rules", "Count", "0"))) {
            section := "Rule" A_Index
            conditions := []
            Loop Min(100, Integer(IniRead(state.path, section, "Count", "0"))) {
                kind := Integer(IniRead(state.path, section, "Kind" A_Index, "0"))
                if kind >= 1 && kind <= state.types.Length
                    conditions.Push({kind: kind, region: IniRead(state.path, section, "Region" A_Index, ""),
                        value: IniRead(state.path, section, "Value" A_Index, ""),
                        enabled: Integer(IniRead(state.path, section, "ConditionEnabled" A_Index, "1")),
                        negated: Integer(IniRead(state.path, section, "ConditionNot" A_Index, "0")),
                        gate: IniRead(state.path, section, "ConditionGate" A_Index, "")})
            }
            mode := Integer(IniRead(state.path, section, "Mode", "1"))
            program := []
            Loop Min(100, Max(0, Integer(IniRead(state.path, section, "ProgramCount", "0")))) {
                block := section "Block" A_Index
                program.Push({kind: IniRead(state.path, block, "Kind", ""),
                    depth: Integer(IniRead(state.path, block, "Depth", "0")),
                    branch: Integer(IniRead(state.path, block, "Branch", "0")),
                    a: IniRead(state.path, block, "A", ""), b: IniRead(state.path, block, "B", ""),
                    c: IniRead(state.path, block, "C", ""), x: IniRead(state.path, block, "X", ""),
                    y: IniRead(state.path, block, "Y", "")})
            }
            state.rules.Push({name: IniRead(state.path, section, "Name", section),
                mode: Max(1, Min(4, mode)), target: IniRead(state.path, section, "Target", ""),
                after: IniRead(state.path, section, "After", ""), once: Integer(IniRead(state.path, section, "Once", "0")),
                skill: Integer(IniRead(state.path, section, "Skill", "0")),
                opening: Integer(IniRead(state.path, section, "Opening", "0")),
                exclude: Integer(IniRead(state.path, section, "Exclude", "0")),
                group: IniRead(state.path, section, "Group", "In-match"),
                action: Max(1, Min(4, Integer(IniRead(state.path, section, "Action", "1")))),
                outputSignal: IniRead(state.path, section, "OutputSignal", ""),
                enabled: Integer(IniRead(state.path, section, "Enabled", "1")), conditions: conditions, program: program})
        }
    }

    static LoadSetup(state) {
        if state.macro.manager.studio && EnvGet("WOLVESVILLE_STUDIO_JSON") = "1"
            return
        count := IniRead(state.path, "Steps", "Count", "")
        if count = ""
            return
        state.steps := []
        Loop Min(100, Max(0, Integer(count))) {
            section := "Step" A_Index
            state.steps.Push({label: IniRead(state.path, section, "Label", section),
                file: IniRead(state.path, section, "File", ""),
                stage: Max(1, Min(6, Integer(IniRead(state.path, section, "Stage", "1")))),
                source: Max(1, Min(3, Integer(IniRead(state.path, section, "Source", "1")))),
                group: IniRead(state.path, section, "Group",
                    IniRead(state.path, section, "Enabled", "1") = "0" ? "Bước tạm tắt" : ""),
                wait: Integer(IniRead(state.path, section, "Wait", "0")),
                region: IniRead(state.path, section, "Region", ""),
                pattern: IniRead(state.path, section, "Pattern", ""), receive: IniRead(state.path, section, "Receive", "")})
        }
    }

    static LoadTransmits(state, path) {
        state.items := []
        Loop Min(200, Max(0, Integer(IniRead(path, "Transmit", "Count", "0")))) {
            section := "Transmit" A_Index
            state.items.Push({name: IniRead(path, section, "Name", section), owner: IniRead(path, section, "Owner", ""),
                source: Integer(IniRead(path, section, "Source", "1")), region: IniRead(path, section, "Region", ""),
                value: IniRead(path, section, "Value", ""), mode: Integer(IniRead(path, section, "Mode", "1")),
                stop: IniRead(path, section, "Stop", ""), payloadExpression: IniRead(path, section, "PayloadExpression", "")})
        }
    }
}
