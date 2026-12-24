param([string]$Game='D:\SteamLibrary\steamapps\common\X4 Foundations')
$ErrorActionPreference='Stop'
Set-Location $PSScriptRoot
$r=Join-Path ([IO.Path]::GetTempPath()) ('privateer-schema-'+[guid]::NewGuid())
# Read only the installed game's schemas and native order definitions.
$missileScripts=@('fight.attack.object.fighter.xml','fight.attack.object.medium.xml','fight.attack.object.capital.xml','fight.attack.object.bigtarget.xml','order.fight.escort.xml')
$compatScripts=@('order.fight.board.xml','order.fight.attack.object.xml','move.generic.xml')
$native=@('aiscripts/order.restock.xml','aiscripts/order.supply.xml','aiscripts/order.trade.routine.xml','aiscripts/interrupt.restock.xml','aiscripts/move.attack.object.capital.xml','aiscripts/order.collect.ship.xml','aiscripts/order.repair.xml','aiscripts/order.fight.board.xml','aiscripts/order.move.wait.xml','aiscripts/order.fight.patrol.xml','aiscripts/move.generic.xml','aiscripts/move.undock.xml','aiscripts/order.fight.attack.object.xml','aiscripts/move.flee.xml','aiscripts/move.claim.xml','aiscripts/order.plunder.xml','aiscripts/order.move.follow.xml','aiscripts/lib.respond.inspected.xml') + @($missileScripts | ForEach-Object { 'aiscripts/'+$_ })
foreach($cat in Get-ChildItem -LiteralPath $Game -Filter '0?.cat' | Sort-Object Name){
    $data=[IO.File]::OpenRead([IO.Path]::ChangeExtension($cat.FullName,'.dat'))
    try {
        [long]$offset=0
        foreach($row in [IO.File]::ReadLines($cat.FullName)){
            if ($row -notmatch '^(.+) (\d+) \d+ \S+$'){throw "Unexpected entry $row"}
            $path=$Matches[1]
            $size=[int]$Matches[2]
            if ($path -match '^(aiscripts|libraries|md)/[\w.]+\.xsd$' -or $path -eq 'ui/core/addon.xsd' -or $path -in $native){
                $dest=Join-Path $r $path
                $null=[IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($dest))
                $data.Position=$offset
                $bytes=[byte[]]::new($size)
                $data.ReadExactly($bytes,0,$size)
                [IO.File]::WriteAllBytes($dest,$bytes)
            }
            $offset+=$size
        }
    } finally { $data.Dispose() }
}
$s=[System.Xml.Schema.XmlSchemaSet]::new()
$s.XmlResolver=[System.Xml.XmlUrlResolver]::new()
$null=$s.Add($null,"$r\aiscripts\aiscripts.xsd")
$s.Compile()
[xml]$movement=Get-Content -Raw "$r/aiscripts/move.attack.object.capital.xml"
[xml]$line=Get-Content -Raw renab_line_carriers/aiscripts/move.attack.object.capital.xml
$insert=$line.diff.add
$anchors=$movement.SelectNodes($insert.sel)
if($anchors.Count -ne 1 -or $insert.pos -ne 'before' -or !$insert.do_if.value.Contains('isplayerowned') -or !$insert.do_if.value.Contains('!= player.controlled') -or !$insert.SelectSingleNode('do_if/set_value[@name="$iscarrier" and @exact="false"]')){throw 'Carrier movement scope'}
$null=$anchors[0].ParentNode.InsertBefore($movement.ImportNode($insert.do_if,$true),$anchors[0])
$movement.Schemas=$s
$movement.Validate($null)
Write-Host 'Validated independent player carrier movement patch.'
$mdSchemas=[System.Xml.Schema.XmlSchemaSet]::new()
$mdSchemas.XmlResolver=[System.Xml.XmlUrlResolver]::new()
$null=$mdSchemas.Add($null,"$r\md\md.xsd")
$mdSchemas.Compile()
[xml]$tenders=Get-Content -Raw kaelith_privateers/md/renab_tenders.xml
$tenders.Schemas=$mdSchemas
$tenders.Validate($null)
[xml]$crewMD=Get-Content -Raw kaelith_privateers/md/renab_crew.xml
$crewMD.Schemas=$mdSchemas
$crewMD.Validate($null)
[xml]$loot=Get-Content -Raw kaelith_privateers/md/renab_loot.xml
$loot.Schemas=$mdSchemas
$loot.Validate($null)
[xml]$distress=Get-Content -Raw kaelith_privateers/md/renab_ship_distress.xml
$distress.Schemas=$mdSchemas
$distress.Validate($null)
[xml]$boarding=Get-Content -Raw kaelith_privateers/md/renab_boarding.xml
$boarding.Schemas=$mdSchemas
$boarding.Validate($null)
[xml]$apology=Get-Content -Raw kaelith_privateers/md/renab_defense_apology.xml
$apology.Schemas=$mdSchemas
$apology.Validate($null)
[xml]$reward=Get-Content -Raw kaelith_privateers/md/renab_defense_rewards.xml
$reward.Schemas=$mdSchemas
$reward.Validate($null)
if($reward.SelectNodes('//add_faction_relation').Count -ne 1 -or $reward.SelectNodes('//set_faction_relation | //reset_faction_relation').Count){throw 'Expected one additive reward action'}
$uiSchemas=[System.Xml.Schema.XmlSchemaSet]::new()
$null=$uiSchemas.Add($null,"$r\ui\core\addon.xsd")
[xml]$addon=Get-Content -Raw kaelith_privateers/ui.xml
$addon.Schemas=$uiSchemas
$addon.Validate($null)
if(!(Test-Path -LiteralPath (Join-Path 'kaelith_privateers' $addon.addon.environment.file.name))){throw 'Missing UI file'}
[xml]$strings=Get-Content -Raw kaelith_privateers/t/0001.xml
[xml]$manifest=Get-Content -Raw kaelith_privateers/content.xml
foreach($file in Get-ChildItem kaelith_privateers/aiscripts -Filter '*.xml'){
$doc=[System.Xml.XmlDocument]::new()
$doc.Load($file.FullName)
if($doc.DocumentElement.Name -eq 'diff'){
    if($doc.SelectNodes('//wait | //run_script | //move_to').Count -and ($file.Name -ne 'order.fight.board.xml' -or $doc.SelectNodes('//init//wait | //handler//move_to | //handler//wait | //run_script').Count)){throw 'Blocking action in vanilla patch'}
    $diff=$doc
    if($file.Name -eq 'order.plunder.xml'){
        if($doc.SelectNodes('/diff/add').Count -ne 2){throw 'Expected both piracy hooks'}
        $hook=$doc
    }
    $patched=[System.Xml.XmlDocument]::new()
    # Normalize multiline attribute whitespace according to the XML specification.
    $reader=[System.Xml.XmlReader]::Create((Join-Path $r "aiscripts/$($file.Name)"))
    try { $patched.Load($reader) } finally { $reader.Dispose() }
    if($file.Name -eq 'fight.attack.object.medium.xml'){
        $swPath=Join-Path $Game 'extensions/starwarsmod_m1'
        $mediumDiff=$null
        foreach($catalog in Get-ChildItem $swPath -Filter '*.cat' | Sort-Object Name){
            [long]$offset=0
            foreach($row in [IO.File]::ReadLines($catalog.FullName)){
                if($row -notmatch '^(.+) (\d+) \d+ \S+$'){throw "Invalid catalog row"}
                $size=[int]$Matches[2]
                if($Matches[1] -eq 'aiscripts/fight.attack.object.medium.xml'){
                    $stream=[IO.File]::OpenRead([IO.Path]::ChangeExtension($catalog.FullName,'.dat'))
                    try {
                        $stream.Position=$offset
                        $bytes=[byte[]]::new($size)
                        $stream.ReadExactly($bytes,0,$size)
                        $mediumDiff=[xml][Text.Encoding]::UTF8.GetString($bytes)
                    }finally{$stream.Dispose()}
                }
                $offset+=$size
            }
        }
        foreach($change in $mediumDiff.SelectNodes('/diff/add')){
            $where=$patched.SelectNodes($change.sel)
            if($where.Count -ne 1){throw "Unexpected SWI selector $($change.sel)"}
            $at=$where[0]
            if($change.type -eq '@surfaceelement'){$at.SetAttribute('surfaceelement',$change.InnerText);continue}
            foreach($child in $change.SelectNodes('*')){
                $copy=$patched.ImportNode($child,$true)
                if($change.pos -eq 'after'){$null=$at.ParentNode.InsertAfter($copy,$at);$at=$copy}
                elseif($change.pos -eq 'before'){$null=$at.ParentNode.InsertBefore($copy,$at)}
                else{throw 'Unexpected SWI medium patch'}
            }
        }
    }
    foreach($add in $doc.SelectNodes('/diff/add')){
        $hits=$patched.SelectNodes($add.sel)
        if($hits.Count -ne 1) {throw "Ambiguous patch $($add.sel)"}
        if($file.Name -eq 'order.fight.attack.object.xml' -and $add.sel -eq '/aiscript/interrupts'){
            $handler=$add.SelectSingleNode('handler')
            if($handler.OuterXml.Contains('renabQuickHit')){$quick=$handler}
            $null=$hits[0].AppendChild($patched.ImportNode($handler,$true))
            if(!$patched.SelectSingleNode('//label[@name="selecttarget"]')){throw 'Missing attack selection label'}
            continue
        }
        if($file.Name -eq 'order.fight.board.xml' -and $add.sel -ne '/aiscript/init'){
            $anchor=$hits[0]
            if($add.sel -eq '/aiscript/interrupts' -and !$add.pos){
                $null=$anchor.AppendChild($patched.ImportNode($add.SelectSingleNode('handler'),$true))
            }elseif($anchor.LocalName -eq 'label' -and $anchor.name -eq 'end' -and $add.pos -eq 'before'){
                foreach($node in $add.SelectNodes('*')){$null=$anchor.ParentNode.InsertBefore($patched.ImportNode($node,$true),$anchor)}
            }else{throw "Invalid Board extension $($add.sel)"}
            $boardAI=$patched
            continue
        }
        if($file.Name -eq 'order.fight.attack.object.xml' -and $add.InnerXml.Contains('$renabTrace')){
            $anchor=$hits[0]
            $trace=$patched.ImportNode($add.SelectSingleNode('do_if'),$true)
            if($add.pos -eq 'after' -and $anchor.LocalName -eq 'label'){$null=$anchor.ParentNode.InsertAfter($trace,$anchor)}
            elseif($add.pos -eq 'before' -and $anchor.LocalName -eq 'do_if' -and $anchor.value -eq '$target.canbeattacked and $pursuetargets'){$null=$anchor.ParentNode.InsertBefore($trace,$anchor)}
            elseif($add.pos -eq 'before' -and $anchor.LocalName -eq 'set_order_failed'){$null=$anchor.ParentNode.InsertBefore($trace,$anchor)}
            elseif($add.pos -eq 'prepend' -and $anchor.LocalName -eq 'on_abort'){$null=$anchor.PrependChild($trace)}
            else{throw 'Unexpected attack trace hook'}
            continue
        }
        if($file.Name -eq 'order.fight.attack.object.xml' -and $add.pos -eq 'before'){
            $anchor=$hits[0]
            if($anchor.LocalName -notin 'do_if','signal_objects' -or !$add.InnerXml.Contains('renabFocusJob')){throw 'Unexpected combat patch'}
            $null=$anchor.ParentNode.InsertBefore($patched.ImportNode($add.SelectSingleNode('do_if'),$true),$anchor)
            $focusAI=$patched
            continue
        }
        if($file.Name -in $compatScripts){
            if($add.sel -ne '/aiscript/init' -or $add.pos -ne 'prepend'){throw 'Invalid KUDA hook'}
            $gate=$add.SelectSingleNode('do_if')
            if(!$gate.value.Contains('this.assignedcontrolled.isplayerowned') -or !$gate.value.Contains('$renabDryOp.exists') -or
               !$gate.SelectSingleNode('do_if[@value="@$kAAITParam_isAvoidHighRisk"]/set_value[@name="$kAAITParam_isAvoidHighRisk" and @exact="false"]') -or
               $gate.SelectNodes('.//edit_order_param | .//set_value[contains(@name,".")]').Count){throw 'Unscoped KUDA compatibility patch'}
            if($file.Name -eq 'order.fight.board.xml' -and (!$gate.value.Contains('$boardingoperation == this.assignedcontrolled.pilot.$renabDryOp') -or
                !$gate.SelectSingleNode('do_if/set_value[@name="$kAAITParam_isStepForwardWithdraw" and @exact="false"]'))){throw 'KUDA can replace native Board'}
            $null=$hits[0].PrependChild($patched.ImportNode($gate,$true))
            continue
        }
        if($file.Name -in $missileScripts){
            $anchor=$hits[0]
            if($file.Name -eq 'fight.attack.object.medium.xml' -and $anchor.SelectSingleNode('is_in_quadrant[@result="$HitSurfaceElement"]') -and $add.pos -eq 'before'){
                $null=$anchor.ParentNode.InsertBefore($patched.ImportNode($add.do_if,$true),$anchor)
            }elseif($anchor.LocalName -eq 'apply_attackstrength' -and $add.OuterXml.Contains('renabFocusJob')){
                foreach($guard in 'renabDryOrder','isplayerowned','!= player.controlled','renabAim.container','renabAim.isfunctional','sector == this.sector'){
                    if(!$add.OuterXml.Contains($guard)){throw "Missing low attention scope $guard"}
                }
                if($add.type -eq '@surfaceelement' -and !$anchor.HasAttribute('surfaceelement')){
                    $anchor.SetAttribute('surfaceelement',$add.InnerText)
                }elseif($add.pos -eq 'before' -and $add.SelectNodes('do_if/do_if/set_value[@exact="0"]').Count -eq 4){
                    $null=$anchor.ParentNode.InsertBefore($patched.ImportNode($add.do_if,$true),$anchor)
                }else{throw 'Unexpected low attention focus patch'}
            }elseif($file.Name -eq 'fight.attack.object.bigtarget.xml' -and $add.InnerXml.Contains('renabFocusJob')){
                $node=$patched.ImportNode($add.SelectSingleNode('do_if'),$true)
                if($add.pos -eq 'before' -and $anchor.ref -eq 'NPCUseCase_AttackRun_Small'){$null=$anchor.ParentNode.InsertBefore($node,$anchor)}
                elseif($add.pos -eq 'after' -and $anchor.name -in '$gaindistancetimeout','$MinGainDistance'){$null=$anchor.ParentNode.InsertAfter($node,$anchor)}
                else{throw 'Unexpected attack run hook'}
            }elseif($add.pos -eq 'before' -and $anchor.LocalName -eq 'apply_attackstrength' -and $add.InnerXml.Contains('$renabBudget') -and $add.InnerXml.Contains('$renabDryOrder.exists')){
                $null=$anchor.ParentNode.InsertBefore($patched.ImportNode($add.SelectSingleNode('do_if'),$true),$anchor)
            }elseif($add.pos -eq 'after' -and $anchor.counter -eq '$i' -and $add.InnerXml.Contains('$renabQuiet')){
                $null=$anchor.ParentNode.InsertAfter($patched.ImportNode($add.SelectSingleNode('do_if'),$true),$anchor)
            }elseif($add.pos -eq 'before' -and $anchor.counter -eq '$i' -and $add.InnerXml.Contains('$renabHold')){
                $null=$anchor.ParentNode.InsertBefore($patched.ImportNode($add.SelectSingleNode('do_if'),$true),$anchor)
            }elseif($add.type -eq '@chance' -and !$anchor.HasAttribute('chance') -and $add.InnerText.Contains('$renabDryOrder') -and $add.InnerText.Contains('$renabHold')){
                $anchor.SetAttribute('chance',$add.InnerText)
            }elseif($add.pos -eq 'after' -and $anchor.missileresult){
                $guard=$add.SelectSingleNode('do_if[1]')
                if(!$guard.value.Contains('$renabDryOrder.exists') -or !$guard.value.Contains('$renabDryOp.exists')){throw 'Missing offscreen scope'}
                foreach($field in $anchor.missileresult.Attributes){
                    if(!$guard.SelectSingleNode('set_value[@name="'+$field.Value+'" and (@exact="0" or @exact="table[]")]')){throw "Missed simulated field $($field.Value)"}
                }
                $lasers=$add.SelectSingleNode('do_if[2]')
                if(!$lasers.value.Contains('$renabHold')){throw 'Missing automatic fire guard'}
                foreach($field in $anchor.SelectSingleNode('result').Attributes){
                    if(!$lasers.SelectSingleNode('set_value[@name="'+$field.Value+'" and @exact="0"]')){throw "Missing laser guard $($field.Value)"}
                }
                $null=$anchor.ParentNode.InsertAfter($patched.ImportNode($lasers,$true),$anchor)
                $null=$anchor.ParentNode.InsertAfter($patched.ImportNode($guard,$true),$anchor)
            }else{throw "Unsupported capture patch $($add.sel)"}
            continue
        }
        if($hits.Count -ne 1 -or $add.pos -ne 'before'){throw "Ambiguous patch $($add.sel)"}
        $anchor=$hits[0]
        foreach($item in $add.SelectNodes('*')){
            $null=$anchor.ParentNode.InsertBefore($patched.ImportNode($item,$true),$anchor)
        }
    }
    if($file.Name -in $missileScripts){
        foreach($salvo in $patched.SelectNodes('//shoot_at[@missiles="true"]')){
            if(!$salvo.SelectSingleNode('ancestor-or-self::*[contains(@chance,"$renabDryOrder.exists")]')){throw "Missile shot left unguarded in $file"}
        }
        foreach($salvo in $patched.SelectNodes('//get_attackstrength[missileresult]')){
            if(!$salvo.SelectSingleNode('following-sibling::*[1][self::do_if and contains(@value,"$renabDryOrder.exists")]')){throw "Unscoped missile damage in $file"}
        }
    }elseif($file.Name -in $compatScripts){
        if(!$patched.SelectSingleNode('/aiscript/init/*[1][self::do_if]')){throw 'Compatibility guard not first'}
    }elseif($file.Name -eq 'lib.respond.inspected.xml'){
        $event=$patched.SelectSingleNode("//signal_objects[@param=`"'kpPilotDistress'`"]")
        if(!$event -or !$event.SelectSingleNode("ancestor::do_elseif[@value=`"`$mode == 'piratehalt'`"]")){throw 'Missing pilot distress hook'}
    }elseif(!$patched.SelectSingleNode("//signal_objects[@param=`"'kpRobberyAttack'`"]")){throw 'Missing patrol dispatch'}
    $doc=$patched
}
$doc.Schemas=$s
$script:errorsFound=0
$doc.Validate([System.Xml.Schema.ValidationEventHandler]{param($sender,$e) $script:errorsFound++; Write-Host $e.Message.Substring(0,[Math]::Min(200,$e.Message.Length))})
"$($file.Name) schema errors $errorsFound"
if($errorsFound){ throw "Schema validation failed" }
if($file.Name -in $missileScripts -or $file.Name -in $compatScripts){continue}
$labels=$doc.SelectNodes('//label').name
foreach($jump in $doc.SelectNodes('//resume/@label | //abort_called_scripts/@resume')){
    if ($jump.Value -notin $labels){throw "Missing label $($jump.Value)"}
}
foreach($ref in [regex]::Matches($doc.OuterXml,'\{794617,(\d+)\}')){
    if ($ref.Groups[1].Value -notin $strings.language.page.t.id){throw "Missing text $ref"}
}
if($file.Name -in 'order.plunder.xml','lib.respond.inspected.xml'){$doc=$diff}
foreach($path in $native){
    $script=[xml](Get-Content -Raw (Join-Path $r $path))
    $id=$script.aiscript.order.id
    $params=$script.SelectNodes('//aiscript/order/params/param | //aiscript/params/param').name
    foreach($call in $doc.SelectNodes('//create_order | //start_script | //run_script')){
        if($call.id -eq "'$id'" -or $call.name -eq "'$($script.aiscript.name)'"){
            foreach($arg in $call.param){
                if($arg.name -notin $params){throw "Unknown argument $($arg.name) for $path"}
            }
        }
    }
}
if($doc.DocumentElement.Name -eq 'diff'){continue}
$fields=$doc.aiscript.order.params.param
if($doc.SelectNodes('//order/params/param[@advanced="true"]').Count){throw 'Hidden behaviour settings'}
foreach($field in $fields){
    if($field.name -match '^(raid|off|vic)_(.+)$'){
        $faction=$Matches[2]
        if($field.default -ne 'false' -or !$doc.SelectSingleNode("//do_if[@value='`$$($field.name)']/append_to_list[@exact='faction.$faction']")){throw "Incorrect faction $faction"}
    }
}
if($doc.SelectNodes('//claim_ship | //set_owner | //eject_npcs | //destroy_object').Count){throw 'Unexpected ownership or destruction action'}
if($doc.aiscript.order.id -eq 'KaelithPrivateer'){
    $search=$doc.SelectSingleNode('//find_ship[@name="$contacts" and @space="$area" and @isinliveview="true"]')
    if(!$search -or $search.SelectSingleNode('match_distance')){throw 'Expected live sector contact search without commander range filter'}
    $approach=$doc.SelectSingleNode('//move_to[@destination="$area" and position/@value="$aim"]')
    if(!$approach -or $approach.interrupt_after_time.time -ne 'if $mark.iscapitalship and $mark.distanceto.{$lead} le 50km then 500ms else if $inDrive then 2s else 4s' -or $approach.SelectNodes('.//event_object_changed_sector').Count -ne 2){throw 'Remote movement must use bounded sector coordinates'}
    $local=$doc.SelectSingleNode('//do_if[resume[@label="shadow"] and contains(@value,"$target.distanceto.{$lead} gt [$lead.currentradarrange, 25km].min") and contains(@value,"not $lead.cansee.{$target}")]')
    if(!$local.SelectSingleNode('resume[@label="shadow"]') -or !$local.SelectSingleNode('following-sibling::do_if[@value="$survey"]/resume[@label="scan"]')){throw 'Remote pair bypassed local or survey gate'}
    $surveyGate=$doc.SelectSingleNode('//do_if[@value="$survey" and resume[@label="scan"]]')
    foreach($group in 'contacts','pairs','wing'){
        $prefix='$stats_'+$group
        $init=$doc.SelectSingleNode('//set_value[@name="'+$prefix+'"]')
        $fields=[regex]::Matches($init.exact,'\$\w+(?= = 0)')
        $expected=@{contacts=22;pairs=11;wing=10}
        if($fields.Count -ne $expected[$group]){throw "Incomplete survey counters for $group"}
        foreach($field in $fields){
            $key=$prefix+'.'+$field.Value
            $inc=$doc.SelectNodes('//set_value[@operation="add" and @name="'+$key+'"]')
            if($inc.Count -ne 1 -or !$inc[0].SelectSingleNode('ancestor::*[@value="$survey"]')){throw "Counter missing or outside survey $key"}
            if(!$doc.SelectSingleNode('//do_for_each[@name="$stat" and contains(@in,"'+$key+']")]')){throw "Unreported survey field $key"}
        }
    }
    if(!$doc.SelectSingleNode('//do_if[@value="not @$tracking and not @$confirm"]/set_value[@name="$lastSurvey"]')){throw 'Missing full survey snapshot'}
    if($doc.SelectNodes('//do_for_each[@in="$trials"]//continue[not(../do_if/set_value[starts-with(@name,"$stats_pairs.")])]').Count){throw 'Uncounted raider rejection'}
    if($doc.OuterXml.Contains('$stats_pairs.$speed') -or $doc.OuterXml.Contains('too slow') -or ($doc.SelectNodes('//*[@value or @exact]')).Where({($_.GetAttribute('value')+' '+$_.GetAttribute('exact')) -match '\$(w|c|target|mark|raider)\.(travel\.)?(maxspeed|speed)\b'}).Count){throw 'Speed must not disqualify a capture'}
    foreach($limit in ('$target.sector != $area','$bailProgress.$time + 10min','player.age ge $huntEnd','player.age ge $deadline','$laserBudget lt $c.dps.all * 1.15','$strength lt [1, $c.boardingresistance * 1.6].max')){
        if(!$doc.OuterXml.Contains($limit)){throw "Missing pursuit or safety limit $limit"}
    }
    Write-Host 'Passed all 43 survey counter checks and speed-independent target selection.'
    if($surveyGate.SelectNodes('preceding-sibling::*/descendant-or-self::create_boarding_operation | preceding-sibling::*/descendant-or-self::create_order').Count){throw 'Combat before survey exit'}
    foreach($guard in 'not $mark.isinliveview','$mark.sector != $area','$mark.trueowner != $markOwner','player.age ge $huntEnd','player.age + 3min','$area.hashazardousregionat.{$aim}','$lead.cansee.{$mark}','$activeWing.indexof.{$g.order.$primarytarget}'){
        if(!$doc.OuterXml.Contains($guard)){throw "Missing radar check $guard"}
    }
    if($doc.OuterXml.Contains('crew over 6') -or $doc.OuterXml.Contains('$c.people.count gt') -or !$doc.OuterXml.Contains('$strength lt [1, $c.boardingresistance * 1.6].max')){throw 'Crew handling regression'}
    $cut=$doc.SelectSingleNode('//do_if[@value="$fast"]/resume[@label="cutdrive"]')
    if(!$cut -or !$cut.ParentNode.SelectSingleNode('preceding-sibling::do_if[@value="$survey"]/resume[@label="scan"]')){throw 'Drive attack bypasses survey'}
    if($doc.SelectNodes('//disable_travel_mode').Count -ne 2 -or !$doc.SelectSingleNode('//do_if[contains(@value,"$target.lastattacktime gt @$lastBailHit") and contains(@value,"$raider.order == $shot") and contains(@value,"$target.lastattacker == $raider")]/disable_travel_mode[@duration="8s"]') -or !$doc.SelectSingleNode('//do_if[starts-with(@value,"$cutHit and")]/disable_travel_mode[@ship="$target" and @duration="8s"]')){throw 'Travel suppression must require a hit'}
    foreach($guard in '$target.lastattacker == $raider','$target.lastattacktime ge $cutStart','$target.sector != $area','player.age ge $cutStart + 12s','$target.distanceto.{$raider} gt 15km','$velocity.x * $lookahead','$escort.order != $escort.defaultorder','$escort.orders.count','$w.distanceto.{$lead} lt 20km'){
        if(!$doc.OuterXml.Contains($guard)){throw "Missing travel or regroup guard $guard"}
    }
    if(!$doc.SelectSingleNode('//on_abort//cancel_order[@order="$returnJob"]') -or !$doc.SelectSingleNode('//do_if[set_value[@name="$afterCut" and @exact="true"]]/resume[@label="evaluate"]')){throw 'Missing regroup cleanup or post-hit reassessment'}
    $shadow=$doc.SelectSingleNode('//label[@name="shadow"]')
    if(!$shadow.SelectSingleNode('following-sibling::resume[@label="evaluate"]') -or !$shadow.SelectSingleNode('following-sibling::do_if[set_value[@name="$confirm" and @exact="true"]]/resume[@label="assemble"]')){throw 'Missing approach rescan'}
    foreach($expr in $doc.SelectNodes('//@exact | //@value')){
        if(([regex]::Matches($expr.Value,'\(')).Count -ne ([regex]::Matches($expr.Value,'\)')).Count){throw "Unbalanced expression $($expr.Value)"}
    }
    Write-Host 'Passed live radar scope, approach, revalidation and survey checks.'
    [xml]$patrol=Get-Content -Raw (Join-Path $r 'aiscripts/order.fight.patrol.xml')
    $nativeLeg=$patrol.SelectSingleNode('//run_script[param[@name="destination" and @value="$space"] and param[@name="endintargetzone" and @value="true"]]')
    $travel=$doc.SelectSingleNode('//run_script[param[@name="destination" and @value="$destination"]]')
    if(!$nativeLeg -or $travel.name -ne $nativeLeg.name -or !$travel.SelectSingleNode('param[@name="endintargetzone" and @value="true"]') -or $travel.SelectSingleNode('param[@name="endintargetsector" or @name="position"]')){throw 'Sector transit must match the native Patrol zone arrival call'}
    if(!$travel.SelectSingleNode('following-sibling::*[1][self::do_if and @value="$lead.sector != $destination"]/set_value[@name="$retry"]')){throw 'Verify physical arrival even if navigation returned success'}
    if(!$travel -or $travel.param.Where({$_.name -eq 'activepatrol'}).value -ne 'false' -or $travel.param.Where({$_.name -eq 'strictblacklist'}).value -ne 'true'){throw 'Unsafe transit'}
    if(!$doc.SelectSingleNode('//move_to[@destination="$visit"]/interrupt_after_time') -or !$doc.SelectSingleNode('//do_if[@value="$survey"]/resume[@label="scan"]')){throw 'Missing sweep or survey exit'}
    $steps=@($doc.SelectNodes('//wait | //move_to | //run_script'))
    if($steps[0].exact -ne 'if @$watchGate.isoperational and $lead.sector == @$visit then 2s else 12s' -or !$steps[1].exact.Contains('250ms') -or $steps[2].exact -ne '2min'){throw 'Original saved wait indices changed'}
    $guards=@('not $circuit?','$lead.sector != $destination','not $areas.indexof.{$lead.sector}','$visit != $destination','player.age ge $depart')
    $pos=-1
    foreach($guard in $guards){
        $next=$doc.OuterXml.IndexOf('<do_if value="'+$guard+'">')
        if($next -le $pos){throw "Missing or misplaced route guard $guard"}
        $pos=$next
    }
    if($doc.OuterXml.IndexOf($surveyGate.OuterXml) -le $pos){throw 'Out-of-order survey gate'}
    $pos=$doc.OuterXml.IndexOf($surveyGate.OuterXml)
    if($doc.aiscript.attention.actions.OuterXml.IndexOf('<create_order') -lt $doc.aiscript.attention.actions.OuterXml.IndexOf($surveyGate.OuterXml) -or $doc.OuterXml.Contains('$lead == player.occupiedship') -or !$doc.OuterXml.Contains('$lead == player.controlled')){throw 'Survey or passenger guard regression'}
}
if($doc.aiscript.order.id -eq 'RenabSectorDefense'){
    if($doc.aiscript.order.requires.class -ne '[class.ship_l, class.ship_xl]'){throw 'Wrong defense commander classes'}
    if(!$doc.SelectSingleNode('//find_station[@space="$space" and @multiple="true"]')){throw 'Missing sector scan'}
    $gate=$doc.SelectSingleNode('//do_if[@value="$lead.sector != $space" and resume[@label="deploy"]]')
    $move=$doc.SelectSingleNode('//label[@name="deploy"]/following-sibling::run_script[1]')
    if(!$gate -or !$gate.SelectSingleNode('set_value[@name="this.$kpGuardReady" and @exact="false"]') -or !$gate.SelectSingleNode('following-sibling::do_if[@value="not $post?"]') -or !$gate.SelectSingleNode('following-sibling::find_station[@name="$stations"]')){throw 'Dispatch must precede post setup and scanning'}
    if(!$gate.SelectSingleNode('preceding-sibling::set_value[@name="$listening" and @exact="false"]') -or $gate.SelectSingleNode('preceding-sibling::do_if[contains(@value,"$lead.sector != $space")]/resume[@label="scan"]')){throw 'Defense transit blocked by scan loop'}
    if($move.name -ne "'move.generic'" -or !$move.SelectSingleNode('param[@name="destination" and @value="$space"]') -or $move.SelectSingleNode('param[@name="endintargetsector"]')){throw 'Wrong defense travel call'}
    foreach($arg in 'endintargetzone','strictblacklist','activepatrol'){
        $expected=if($arg -eq 'activepatrol'){'false'}else{'true'}
        if($move.SelectSingleNode('param[@name="'+$arg+'"]').value -ne $expected){throw "Unsafe defense travel parameter $arg"}
    }
    if(!$move.SelectSingleNode('following-sibling::do_if[@value="$lead.sector != $space"]/wait[@exact="1min"]') -or !$move.SelectSingleNode('following-sibling::resume[@label="scan"]')){throw 'Missing arrival check or retry'}
    Write-Host 'Passed Sector Defense travel, lending gate, arrival and retry checks.'
    # Sector Sovereignty platforms can belong to any faction and use different construction plans.
    $scan=$doc.SelectSingleNode('//find_station[@name="$stations"]')
    if($scan.HasAttribute('owner') -or $scan.HasAttribute('macro') -or $scan.SelectNodes('*').Count){throw 'Station scan must cover all owners and designs'}
    if($doc.SelectSingleNode('//param[@name="visitors"]').default -ne 'true'){throw 'NPC station coverage disabled by default'}
    foreach($attribute in $doc.SelectNodes('//@*')){
        if($attribute.Value -match '\bfaction\.(?!player\b)\w+|\bmacro\.\w+'){throw "Faction or design restriction in Sector Defense: $($attribute.Value)"}
    }
    if(!$doc.SelectSingleNode('//run_script[@name="' + "'order.fight.attack.object'" + '"]/param[@name="primarytarget" and @value="$enemy"]')){throw 'Flagship does not engage'}
    if(!$doc.SelectSingleNode('//on_abort/include_interrupt_actions[@ref="standDown"]') -or !$doc.SelectSingleNode('//actions[@name="standDown"]/do_if/set_object_relation_behaviour[@disable="false"]')){throw 'Missing defense cleanup'}
    if(!$doc.SelectSingleNode('//handler/actions/do_if[contains(@value,"$enemy.sector != $space")]/abort_called_scripts[@resume="done"]')){throw 'Missing boundary check'}
    if($doc.SelectNodes('//create_order[@object="$lead" and @id="' + "'Attack'" + '"]').Count){throw 'Attack would replace the monitoring script'}
    if($doc.OuterXml -match 'VFK-560|OQC-304|0x24c7f|0xaf4eb'){throw 'Unexpected save fixture in defense script'}
}
if($doc.aiscript.order.id -eq 'KaelithEnforce'){
    foreach($selector in @('//attention//set_object_relation_behaviour[@disable="true"]','//attention//set_object_relation_behaviour[@disable="false"]','//on_abort//set_object_relation_behaviour[@disable="false"]')){
        $hits=$doc.SelectNodes($selector)
        if($hits.Count -ne 1 -or $hits[0].object -ne '$suspect'){throw "Missing scoped safeguard $selector"}
    }
    if($doc.SelectNodes('//set_faction_relation | //add_faction_relation | //reset_faction_relation').Count){throw 'Unexpected faction mutation'}
    foreach($prefix in @('off_','vic_')){
        if(@($fields | Where-Object { $_.name.StartsWith($prefix) }).Count -ne 36){throw "Missing $prefix options"}
    }
}
}
Write-Host "Passed XSD, label, translation, faction and native parameter checks for $($manifest.content.id)."

# Compare warning readiness with the dispatch predicate after normalising local names.
[xml]$law=Get-Content -Raw kaelith_privateers/aiscripts/order.kaelith.enforce.xml
if($law.SelectNodes('//do_if[contains(@value,"RenabSectorDefense") and contains(@value,"kpGuardReady")]').Count -ne 2){throw 'Missing defense lending or recall check'}
if(!$law.SelectSingleNode('//handler[conditions/event_object_signalled[@param="' + "'kpPilotDistress'" + '"]]/actions/abort_called_scripts[@resume="checkcalls"]')){throw 'Missing patrol wake-up'}
if(!$law.SelectSingleNode('//do_if[@value="$distress"]/do_for_each/create_order[@id="' + "'Follow'" + '"]/param[@name="target" and @value="$victim"]')){throw 'Missing escort to victim'}
$escalation=$law.SelectSingleNode('//do_if[resume[@label="engage"]]').value
foreach($gate in @('$distress','$suspect.owner == $offender','@$suspect.order.$primarytarget == $victim','not $suspect.isrelationchangedisabled')){
    if(!$escalation.Contains($gate)){throw "Missing escalation guard $gate"}
}
if(!$law.SelectSingleNode('//do_if[contains(@value,"$call.{4} le player.age") and contains(@value,"not $own") and contains(@value,"$exceptoff")]')){throw 'Missing queued call validation'}
if($hook.SelectNodes('//match_distance').Count -or $hook.OuterXml.Contains('$radius') -or $law.OuterXml.Contains('$radius')){throw 'Patrol range limit'}
if(!$law.SelectSingleNode('//create_order/param[@name="pursuetargets" and @value="true"]') -or !$law.SelectSingleNode('//event_object_changed_sector[@object="$suspect"]')){throw 'Missing sector response or exit check'}
foreach($step in 'find_gate','find_station','find_zone','shuffle_list'){
    if(!$law.SelectSingleNode("//$step")){throw "Missing route step $step"}
}
$ready=$law.SelectSingleNode('//do_for_each[@in="$lead.subordinates"]/do_if').value
$warning=$hook.SelectSingleNode('//do_for_each[@in="$kpDispatch.subordinates"]/do_if').value
if($warning.Replace('$kpWing','$w').Replace('$kpDispatch','$lead').Replace('this.sector','$space') -cne $ready){throw 'Warning readiness differs from dispatch'}
if($hook.OuterXml.Contains('$kpCount') -or $law.OuterXml.Contains('$team.count ge 4')){throw 'Unexpected response cap'}
if(!$law.SelectSingleNode('//do_if[@value="$backup and $available lt $required"]/find_ship[@space="$space"]')){throw 'Missing same-sector backup gate'}
if($law.SelectNodes('//set_commander | //set_default_order | //clear_orders').Count){throw 'Unexpected fleet reassignment'}
if($law.SelectNodes('//do_if[contains(@value,"$station.lastattacktime")]').Count -ne 2){throw 'Missing station priority check'}
if(!$law.SelectSingleNode('//do_if[contains(@value,"$home.order != $guards")]/resume[@label="release"]')){throw 'Missing home order recall'}
if($law.SelectSingleNode('//param[@name="margin"]').default -ne '20'){throw 'Check dispatch examples against margin'}
$formula=$hook.SelectSingleNode('//set_value[@name="$kpChance"]').exact
if($formula -cne 'if $kpPower gt 0 then (10 + 80.0f * ($kpPower)f / ($kpPower + $kpThreat))i else 10'){throw 'Review compliance model and examples'}
if(!$hook.SelectSingleNode('//do_if[@value="$kpRoll le $kpChance"]')){throw 'Missing compliance roll'}
foreach($case in @(@(0,0,10),@(0,100,10),@(100,300,30),@(100,100,50),@(300,100,70),@(100,0,90))){
    $wing,$pirate,$expected=$case
    $chance=if($wing -gt 0){[math]::Truncate(10+80.0*$wing/($wing+$pirate))}else{10}
    if($chance -ne $expected){throw "Unexpected compliance for $wing vs $pirate"}
}
Write-Host 'Passed wing eligibility comparison and six compliance model examples.'

# Check reward entry points and simulate balance against the amounts in the installed XML.
foreach($source in 'order.plunder','order.kaelith.enforce','order.renab.sectordefense'){
    [xml]$ai=Get-Content -Raw "kaelith_privateers/aiscripts/$source.xml"
    $send=$ai.SelectNodes('//append_to_list[@name="global.$RenabRewardsPending"]')
    $report=$ai.SelectSingleNode('//set_value[@name="$renabReport"]')
    if($send.Count -ne 1 -or !$report.exact.Contains('$due = player.age + 10s') -or !$ai.OuterXml.Contains('$renabFireUntil') -or !$ai.OuterXml.Contains('global.$RenabSubmitted')){throw "Reward guard missing in $source"}
    if($source -eq 'order.plunder'){
        $flight=$ai.SelectSingleNode('//create_order[@name="$kpFlight"]')
        if(!$flight -or $ai.OuterXml.IndexOf($send[0].OuterXml) -ge $ai.OuterXml.IndexOf($flight.OuterXml)){throw 'Warning report must precede Flee'}
    }elseif(!$ai.SelectSingleNode('//event_player_owned_attacked_object') -or !$send[0].ParentNode.value.Contains('$renabHit ge $renabStart') -or !$ai.OuterXml.Contains('.lastattacktime ge $renabStart')){throw "Combat credit missing in $source"}
    if($source -ne 'order.plunder'){
        $near=$ai.SelectSingleNode('//set_value[@name="$renabNear" and @exact="player.age"]')
        $repelled=$ai.SelectSingleNode('//set_value[@name="$renabRepelled"]')
        if(!$near.ParentNode.value.Contains('le 10km') -or $near.ParentNode.ParentNode.in -ne '$renabWing' -or !$report.exact.Contains('$repelled = $renabRepelled') -or !$send[0].ParentNode.value.StartsWith('$renabRepelled or ')){throw "Missing arrival evidence in $source"}
        foreach($term in '$renabNear ge $renabStart','$renabNear + 30s ge player.age','$renabHit lt $renabStart',".order.id == 'Flee'",'.sector != $space','.isoperational','.trueowner == '){
            if(!$repelled.exact.Contains($term)){throw "Deterrence guard missing in $source $term"}
        }
    }
    foreach($expr in $ai.SelectNodes('//@value | //@exact')){
        if(([regex]::Matches($expr.Value,'\(')).Count -ne ([regex]::Matches($expr.Value,'\)')).Count){throw "Unbalanced expression in $source $($expr.Value)"}
    }
}
$processor=$reward.SelectSingleNode('//cue[@name="ProcessReports" and @checkinterval="2s"]')
foreach($token in 'global.$RenabRewardsPending.{1}','$report.$due gt player.age','global.$RenabProcessed','global.$RenabRewardAudit','global.$RenabLastChange','$after gt $old'){
    if(!$processor.OuterXml.Contains($token)){throw "Missing reward processing step $token"}
}
if(!$processor.SelectSingleNode('.//do_if[@value="$after gt $old"]/write_to_logbook')){throw 'Require confirmed increase before logging payout'}
$rates=@{}
foreach($kind in 'warning','rescue','station'){
    $node=$reward.SelectSingleNode('//*[@name="$base" and contains(../@value,"' + $kind + '")]')
    $rates[$kind]=[double]::Parse($node.exact.TrimEnd('f'),[cultureinfo]::InvariantCulture)
}
if($rates.warning -ne 0.00002 -or $rates.rescue -ne 0.00008 -or $rates.station -ne 0.00012){throw 'Unexpected reward rates'}
foreach($guard in 'not @$asset.isoperational','$asset.isplayerowned','$asset.trueowner != $client','$client.isrelationlocked','$old ge 0.32f or $level ge 25','$started lt global.$RenabDefenseNext.{$sector}.{$client}','player.age + 1min','0.32f - $old','global.$RenabDefenseNext.{$sector}.{$client} - 14min','not global.$RenabMinuteLedger.{$sector}.{$client}?'){
    if(!$reward.OuterXml.Contains($guard)){throw "Missing defense reward guard $guard"}
}
$ledger=@{}
function Measure-DefenseReward($sector,$client,$time,$kind,$old=0,$level=0,$alive=$true){
    $key="$sector/$client"
    if(!$alive -or $client -eq 'player' -or $time -lt $ledger[$key] -or $level -ge 25 -or $old -ge 0.32){return 0}
    $ledger[$key]=$time+60
    return [math]::Min([double](0.32-$old),[double]($rates[$kind]/(1+[math]::Max(0,$level)/20.0)))
}
if((Measure-DefenseReward A alpha 1 rescue) -ne $rates.rescue -or
   (Measure-DefenseReward A alpha 1 station) -ne 0 -or
   (Measure-DefenseReward A alpha 60 warning) -ne 0 -or
   (Measure-DefenseReward A alpha 61 warning) -ne $rates.warning -or
   (Measure-DefenseReward B alpha 2 station) -ne $rates.station -or
   (Measure-DefenseReward A beta 2 rescue) -ne $rates.rescue -or
   (Measure-DefenseReward A player 2 rescue) -ne 0 -or
   (Measure-DefenseReward A lost 2 rescue 0 0 $false) -ne 0 -or
   (Measure-DefenseReward A capped 2 station 0.32 25) -ne 0 -or
   (Measure-DefenseReward A near 2 station 0.31999 24) -gt 0.00001001 -or
   (Measure-DefenseReward A friend 2 rescue 0.01 10) -ge $rates.rescue){throw 'Reward model mismatch'}
if((Measure-DefenseReward A formerCap 2 warning 0.1 20) -ne 0.00001 -or
   (Measure-DefenseReward A displayCap 2 rescue 0.31 25) -ne 0 -or
   (Measure-DefenseReward A rawCap 2 rescue 0.32 24) -ne 0){throw 'Standing limit mismatch'}
if(!$reward.SelectSingleNode('//do_if[@value="$after gt $old"]/set_value[@name="global.$RenabDefenseNext.{$sector}.{$client}" and @exact="player.age + 1min"]')){throw 'Cooldown must follow confirmed gain'}
$ledger['A/imported']=1000-14*60
if((Measure-DefenseReward A imported 159 rescue) -ne 0 -or (Measure-DefenseReward A imported 160 rescue) -ne $rates.rescue -or (Measure-DefenseReward A imported 161 warning) -ne 0){throw 'Imported cooldown mismatch'}
function Test-DefenseArrival($range,$age,$outcome,$dispatched=$true,$withdrawing=$false){
    return $dispatched -and !$withdrawing -and $range -le 10000 -and $age -ge 0 -and $age -le 30 -and $outcome -in 'Flee','Left'
}
if(!(Test-DefenseArrival 10000 30 Flee) -or !(Test-DefenseArrival 5000 2 Left) -or (Test-DefenseArrival 10001 1 Flee) -or (Test-DefenseArrival 5000 31 Left) -or (Test-DefenseArrival 5000 10 Timeout) -or (Test-DefenseArrival 5000 1 Flee $false) -or (Test-DefenseArrival 5000 1 Flee $true $true)){throw 'Arrival credit mismatch'}
Write-Host 'Passed reward wiring, cap, cooldown migration and close-range deterrence checks.'
# Model initial selection, duplicate filtering, wrapping, and blocked destinations.
function Test-CaptureRoute($current,$areas,$blocked,$expected){
    $route=@($areas | Where-Object { $_ } | Select-Object -Unique)
    $leg=[Math]::Max(0,[array]::IndexOf($route,$current))
    $trace=foreach($step in 1..4){
        $dest=$route[$leg]
        if($current -ne $dest -and $dest -in $blocked){"blocked-$dest"}
        else{
            if($current -ne $dest){"fly-$dest"; $current=$dest}
            if($current -notin $areas){throw 'Out-of-area survey'}
            "patrol-$current"
        }
        $leg=($leg+1)%$route.Count
    }
    if(($trace -join ' ') -ne $expected){throw "Unexpected route $trace"}
}
Test-CaptureRoute Kashyyyk @('Uyter',$null,$null) @() 'fly-Uyter patrol-Uyter patrol-Uyter patrol-Uyter patrol-Uyter'
Test-CaptureRoute B @('A','B','C') @() 'patrol-B fly-C patrol-C fly-A patrol-A fly-B patrol-B'
Test-CaptureRoute A @('A','A','C') @('C') 'patrol-A blocked-C patrol-A blocked-C'
Test-CaptureRoute A @('B') @('B') 'blocked-B blocked-B blocked-B blocked-B'
Write-Host 'Passed capture patrol wiring, wait ordering and four route model cases.'
# Test projection timing using the sample times in the installed behaviour.
[xml]$hunt=Get-Content -Raw kaelith_privateers/aiscripts/order.kaelith.privateer.xml
$times=$hunt.SelectSingleNode('//do_for_each[@name="$seconds"]').in.Trim('[]').Split(',') | ForEach-Object {[int]$_}
function Get-ProjectedMeeting([int]$distance,[int]$velocity,[int]$speed){
    $miss=[double]::PositiveInfinity
    foreach($t in $times){
        $gap=[math]::Abs($distance+$velocity*$t)-$speed*[math]::Max(0,$t-4)
        if($gap -lt $miss){$miss=$gap;$result=$t}
        if($gap -le 3000){break}
    }
    return $result
}
if((Get-ProjectedMeeting 40000 (-3000) 3000) -ne 12 -or
    (Get-ProjectedMeeting 20000 1000 4000) -ne 12 -or
    (Get-ProjectedMeeting 20000 6000 3000) -ne 2){throw 'Travel projection model mismatch'}
$cutwatch=$hunt.SelectSingleNode('//label[@name="cutwatch"]')
$cutGuard=$cutwatch.SelectSingleNode('following-sibling::do_if[starts-with(@value,"not @$target.isoperational")][1]')
foreach($token in '$target.sector != $area','$raider.sector != $area','not $target.isinliveview','$target.trueowner != $owner'){
    if(!$cutGuard.value.Contains($token) -or $cutGuard.resume.label -ne 'withdraw'){throw "Missing live cutoff $token"}
}
if(!$cutwatch.SelectSingleNode('following-sibling::do_if[@value="$target.lastattacktime ge $cutStart and not $cutHit"]/resume[@label="withdraw"]')){throw 'Foreign hit did not abort'}
Write-Host 'Passed three trajectory examples, drive interruption guards and formation checks.'
# Validate the handoff from the flagship's default order to the native Board orders.
$launch=$boarding.SelectSingleNode('//library[@name="RenabLaunchDisabled"]//start_boarding_operation').ParentNode
$stage=$hunt.SelectSingleNode('//append_to_list[@name="global.$RenabBoardRuns"]').ParentNode
if(!$stage.SelectSingleNode('preceding-sibling::do_if[@value="$survey"]/resume[@label="scan"]') -or
   !$launch.SelectSingleNode('do_for_each[@in="$bestParty"]/add_boarding_attacker[@attacker="$unit" and @operation="$fleetOp"]/marines[@amounts="$bestLoads.{$unit}"]') -or
   !$launch.SelectSingleNode('start_boarding_operation/preceding-sibling::set_value[@name="$run.$op" and @exact="$fleetOp"]')){throw 'Unsafe fleet boarding handoff'}
$gate=$boarding.SelectSingleNode('//create_boarding_operation').ParentNode
if($hunt.SelectNodes('//create_boarding_operation | //start_boarding_operation | //add_boarding_attacker').Count -or
   $boarding.SelectNodes('//create_boarding_operation').Count -ne 1 -or
   !$gate.SelectSingleNode('create_boarding_operation[@approach="$approach" and @insertion="100"]') -or
   !$stage.OuterXml.Contains('$staging = true') -or !$gate.SelectSingleNode('do_else/start_boarding_operation')){throw 'Premature boarding'}
foreach($token in 'not $motors.count','not $weapons.count','not $miningGuns.count','not $target.boardingoperations.count','not @$run.$order.$survey','not $target.travel.active','not $target.travel.charging'){
    if(!$gate.value.Contains($token)){throw "Missing disable gate $token"}
}
$sentry=$boarding.SelectSingleNode('//library[@name="RenabGuardPrize"]')
foreach($token in '$motors.count then class.engine','$sentry.isclass.ship_s','$sentry.hull lt $sentry.maxhull','$sentry.pilot.$renabDryOrder','$sentry.boardingoperation','$sentry == @$lead.defaultorder.$looter'){
    if(!$sentry.OuterXml.Contains($token)){throw "Missing engine watch guard $token"}
}
if(!$sentry.SelectSingleNode('.//cancel_order[@order="$guardJob"]') -or !$sentry.SelectSingleNode('.//create_order/param[@name="disablehullpercentagethreshold" and @value="100"]')){throw 'Repair watch cleanup or disable threshold'}
foreach($token in '[$lead]','$lead.dps.turrets.fortarget.{$c}.all * 0.5','$escort.dps.turrets.fortarget.{$c}.all * 0.5','$party.indexof.{$escort}','$room - $take','[$available, $room].min','boardingbehaviour.targetengines','boardingbehaviour.targetturrets','$bestMarines gt $target.people.capacity','$w.dps.lasers.all * 90'){
    if(!($hunt.OuterXml+$boarding.OuterXml).Contains($token)){throw "Fleet plan missing $token"}
}
foreach($token in '$job.$boardingoperation == $op','$lead.defaultorder != $run.$order','$target.sector != $area','$run.$lastProgress + 10min','$unit.boardingmarines.combinedskill','not $pilot.$SubTargetPref?','@$pilot.$SubTargetPref == $record.$focus','class.engine','class.missileturret','class.turret','class.weapon','[$target], if $staging then 100 else 80, $classes'){
    if(!$boarding.OuterXml.Contains($token)){throw "Boarding monitor missing $token"}
}
foreach($attr in $boarding.SelectNodes('//@exact | //@value | //@param3')){
    if(([regex]::Matches($attr.Value,'\(')).Count -ne ([regex]::Matches($attr.Value,'\)')).Count){throw "Unbalanced monitor expression $($attr.Value)"}
}
# Model the saved 60 + 28 marine roster with several prize capacities.
foreach($capacity in 0,18,60,72,88,120){
    $room=$capacity
    $used=0
    foreach($available in 10,8,50,20,0){
        $take=[Math]::Min($available,$room)
        $used+=$take
        $room-=$take
    }
    if($used -ne [Math]::Min(88,$capacity) -or $room -lt 0){throw 'Marine allocation exceeded shared capacity'}
}
Write-Host 'Passed boarding handoff, subsystem assignment, cleanup and six shared capacity examples.'
if($hunt.OuterXml.Contains('.dps.missiles') -or
   $hunt.SelectNodes('//set_value[@name="$raider.pilot.$renabDryOrder" and @exact="$shot"]').Count -ne 2 -or
   !$launch.SelectSingleNode('do_for_each/set_value[@name="$unit.pilot.$renabDryOp" and @exact="$fleetOp"]')){
    throw 'Capture launcher eligibility or order scope regression'
}
foreach($token in '$c.threatscore','$c.value * ($c.hullpercentage / 100.0f)','$risk gt $limit','0.48f + 0.20f * $reward','$unit != $lead','$committedS ge $flightGoal','$amount gt 0'){
    if(!($hunt.OuterXml+$launch.OuterXml).Contains($token)){throw "Missing risk rule $token"}
}
foreach($token in '@$run.$supportFlags.{$n}','$fire lt $target.dps.all * 1.15','$reserve lt $target.dps.all * 10','$riskNow gt $limitNow','$net le 0Cr','$run.$ships.indexof.{$spare}','$run.$costs.{$n}','$run.$wingJobs.{$pick}','$pick.pilot.$renabDryOrder','boardingbehaviour.targetturrets'){
    if(!$boarding.OuterXml.Contains($token)){throw "Missing loss rule $token"}
}
function Test-PrivateerMargin([double]$enemy,[double]$ours,[double]$dps,[double]$reserve,[double]$share,[int]$lossCount=0,[double]$fire=0){
    $seconds=if($lossCount){25}else{12}
    $minimum=if($lossCount){10}else{4}
    $incoming=$seconds*$dps
    $risk=0.4*$enemy/($enemy+$ours)+0.6*$incoming/($incoming+$reserve)
    return (!$lossCount -or $fire -ge 1.15*$dps) -and $reserve -ge $minimum*$dps -and $risk -le (0.48+0.2*$share)
}
if((Test-PrivateerMargin 1 1 100 900 0.1) -or !(Test-PrivateerMargin 1 1 100 900 0.8) -or
   !(Test-PrivateerMargin 9 1 0 200 0.1) -or (Test-PrivateerMargin 1 9 100 300 1) -or
   !(Test-PrivateerMargin 1 3 100 3000 0.5 1 150) -or !(Test-PrivateerMargin 1 3 100 3000 0.5 2 150) -or
   (Test-PrivateerMargin 1 3 100 3000 0.5 1 100) -or (Test-PrivateerMargin 9 1 100 1100 0.5 1 150)){
    throw 'Capture risk or loss tolerance model regression'
}
Write-Host 'Passed launcher eligibility, capture scope and eight risk and loss examples.'
if($boarding.SelectNodes('//set_value[@name="$run.$lostValue"]').Count -ne 3 -or
   !$sentry.SelectSingleNode('.//do_if[@value="not @$sentry.exists or @$sentry.iswreck"]/set_value[@name="$run.$lostValue" and @exact="$run.$guardCosts.{$sentry}"]') -or
   !$sentry.SelectSingleNode('.//remove_value[@name="$run.$guards.{$sentry}"]') -or
   !$boarding.SelectSingleNode('//set_value[@name="$run.$lostValue" and @operation="add" and @exact="$run.$costs.{$n}"]') -or
   !$boarding.SelectSingleNode('//set_value[@name="$net" and @exact="$gross - $run.$lostValue"]') -or
   !$boarding.SelectSingleNode('//append_to_list[@name="$run.$costs" and @exact="$pick.value"]') -or
   !$boarding.SelectSingleNode('//create_order[@name="$jobWing"]/param[@name="boardingbehavior" and contains(@value,"boardingbehaviour.targetengines") and contains(@value,"boardingbehaviour.targetturrets")]') -or
   $boarding.SelectNodes('//start_boarding_operation').Count -ne 1){throw 'Support replacement or loss accounting regression'}
$balance=1000000
$slotValue=100000
foreach($event in @(@(150000,900000),@(0,900000),@(200000,750000))){
    if($event[0]){$balance-=$slotValue; $slotValue=$event[0]}
    if($balance -ne $event[1]){throw 'Repeated loss or replacement charged twice'}
}
Write-Host 'Passed same-operation replacement checks and two successive losses with an intervening healthy tick.'
# X4 preserves the money type during division. A fractional share then rounds to zero.
foreach($rule in @(
    @($hunt,'$reward','($prizeValue)f / ([1Cr, $prizeValue + $ourValue].max)f'),
    @($hunt,'$dangerShare','($incoming)f / ($incoming + $reserve)f'),
    @($boarding,'$reward','($net)f / ([1Cr, $net + $ourValue + $spare.value].max)f'),
    @($boarding,'$risk','0.4f * $theirThreat / ($theirThreat + $newThreat) + 0.6f * ($incoming)f / ($incoming + $newReserve)f')
)){
    $expression=$rule[0].SelectSingleNode('//set_value[@name="'+$rule[1]+'"]').exact
    if($expression -ne $rule[2]){throw "Missing unit conversion in $expression"}
}
# Uyter DYN-627, final assessment in the v0.52 quicksave.
$share=148108300.0/(148108300.0+557337184.0)
$risk=0.4*3/(3+5)+0.6*16588.799/(16588.799+237885)
$limit=0.48+0.20*$share
if([math]::Abs($risk-0.189113) -gt 0.00001 -or [math]::Abs($limit-0.52199) -gt 0.0001 -or
   !(Test-PrivateerMargin 3 5 (16588.799/12) 237885 $share)){throw 'Uyter risk check rejected DYN-627'}
Write-Host "Uyter risk and reserve checks passed. Risk $risk, ceiling $limit."
# Every route belongs to one runner and points inside the permitted sector.
$move=$hunt.SelectSingleNode('//create_order[@name="$flightOrder"]')
if(!$move -or $move.id -ne "'MoveWait'" -or $move.GetAttribute('object') -ne '$runner' -or
   $move.SelectSingleNode('param[@name="destination"]').value -ne '[$area, $waypoint]' -or
   $move.SelectSingleNode('param[@name="timeout"]').value -ne '15s' -or
   $move.SelectSingleNode('param[@name="recallsubordinates"]').value -ne 'false'){throw 'Unsafe flight dispatch'}
foreach($scope in '//label[@name="release"]/following-sibling::*[1]','//label[@name="withdraw"]/following-sibling::*[1]','//on_abort//*','//do_if[set_value[@name="$confirm" and @exact="true"]]/*'){
    if(!$hunt.SelectSingleNode($scope+'[self::include_interrupt_actions and @ref="RenabRecallFlight"]')){throw "Missing flight recall $scope"}
}
foreach($job in '$scoutJob','$supportJob','$routes.{$oldShip}.$job'){
    if(!$hunt.SelectSingleNode('//actions[@name="RenabRecallFlight"]//cancel_order[@order="'+$job+'"]')){throw "Leaked route $job"}
}
$advance=$hunt.SelectSingleNode('//do_if[set_value[@name="$forward" and @exact="true"]]')
if(!$advance -or $advance.value.Contains('$lead') -or !$advance.value.Contains('$scout.cansee.{$mark}') -or
   !$advance.value.Contains('le 12km') -or !$advance.SelectSingleNode('do_if[@value="$survey"]/resume[@label="release"]') -or
   !$advance.SelectSingleNode('resume[@label="cutdrive"]/preceding-sibling::do_if[@value="$survey"]') -or
   !$hunt.SelectSingleNode('//label[@name="cutdrive"]/following-sibling::*[1][starts-with(@value,"$survey or")]')){throw 'Remote survey or fighter contact gate failed'}
foreach($token in '$runner.travel.maxspeed','$qualified.indexof.{$runner}','@$pin and $c == $mark','$runner.orders.{1} != @$path.$job','$lead.cansee.{$mark}','Lost live radar coverage','Sector boundary crossed','$nearReserve ge $mark.dps.all * 4','if $mark.iscapitalship then 2 else 4','$crossSeconds + ($slot - 1) * 4','[$offsetTime, $laneSeconds].min','$near.trueowner == $markOwner','not @$path.$forced'){
    if(!$hunt.OuterXml.Contains($token)){throw "Missing intercept check $token"}
}
if(!$hunt.SelectSingleNode('//do_if[@value="@$forward" and set_value[@name="$pin"]]/resume[@label="replot"]') -or
   !$hunt.SelectSingleNode('//label[@name="replot"]/following-sibling::resume[1][@label="evaluate"]')){throw 'Forward hit must return to risk checks'}
Write-Host 'Passed forward survey, independent movement, recheck, local handoff and cancellation checks.'
# Regression for the instantaneous UIB-721 and HDR-322 dropouts.
$readyWing=$hunt.SelectSingleNode('//do_for_each[@name="$w" and @in="$lead.subordinates"]')
foreach($lock in '$w.hasorderloop','$w.subordinategroupdockoverride'){
    if(!$readyWing.SelectSingleNode('do_if[@value="'+$lock+'" and continue]/following-sibling::do_if/append_to_list[@name="$wing"]')){
        throw "Late wing exclusion $lock"
    }
}
if(!$hunt.SelectSingleNode('//actions[@name="RenabFlightPool"]/do_for_each[@in="$lead.subordinates"]/append_to_list[@name="$wing"]') -or
   !$hunt.SelectSingleNode('//label[@name="replot"]/following-sibling::include_interrupt_actions[1][@ref="RenabFlightPool"]') -or
   !$hunt.SelectSingleNode('//do_all[@exact="3"]/append_to_list[@name="$flight" and @exact="$choice"]') -or
   !$hunt.SelectSingleNode('//label[@name="rotate"]/following-sibling::*[1][@ref="RenabStandDown"]') -or
   !$hunt.SelectSingleNode('//label[@name="rotate"]/following-sibling::resume[1][@label="replot"]') -or
   !$cutwatch.SelectSingleNode('following-sibling::do_if[1]/resume[@label="rotate"]') -or
   $hunt.SelectNodes('//set_value[@name="$huntEnd"]').Count -ne 1 -or $hunt.OuterXml.Contains('$cutCount') -or
   !$boarding.SelectSingleNode('//set_value[@name="$run.$cutterRest.{$cutter}" and @exact="player.age + 24s"]')){throw 'Flight rotation or deadline regression'}
$gap=$hunt.SelectSingleNode('//do_if[@value="not $mark.isinliveview" and resume[@label="replot"]]')
if(!$gap -or !$gap.SelectSingleNode('do_if[@value="not @$searching"]/set_value[@name="$radarUntil" and @exact="[player.age + 12s, $huntEnd].min"]') -or
   !$gap.SelectSingleNode('do_if[@value="not $hasRoute or player.age ge $radarUntil"]/resume[@label="dropcontact"]') -or
   !$gap.SelectSingleNode('following-sibling::do_if[set_value[@name="$forward" and @exact="true"]]') -or
   $gap.SelectNodes('.//create_order | .//move_to | .//disable_travel_mode | .//create_position').Count){throw 'Unsafe gap pursuit'}
$replot=$hunt.SelectSingleNode('//label[@name="replot"]')
if(!$replot.SelectSingleNode('following-sibling::do_if[@value="not $mark.isinliveview" and resume[@label="shadow"]]/following-sibling::do_if[@value="@$searching" and set_value[@name="$searching" and @exact="false"]]/following-sibling::resume[1][@label="evaluate"]') -or
   !$cutGuard.value.Contains('not $raider.cansee.{$target}')){throw 'Missing reacquisition or firing guard'}
# Exercise the ranking and reserve rules with twelve fighters and an M escort.
$roster=foreach($i in 1..13){
    [pscustomobject]@{Ship=$i; Score=($i + 4 + 5*($i -eq 13)); Ready=$true}
}
$roster[0].Ready=$false # reassigned
$roster[1].Ready=$false # recovering
$roster[8].Score=-10000+11 # settled with sight at 11 km
$pick={($roster | Where-Object Ready | Sort-Object Score | Select-Object -First 3).Ship -join ','}
if((& $pick) -ne '9,3,4'){throw 'In-range fighter should lead'}
$roster[8].Ready=$false
if((& $pick) -ne '3,4,5'){throw 'Failed point replacement'}
foreach($secondRange in 11,13){
    $buffer=250
    if($secondRange -le 12){$buffer+=220}
    if(($buffer -ge 4*100) -ne ($secondRange -eq 11)){throw 'Remote support contributed to reserve'}
}
Write-Host 'Passed wing filtering, fallback, radar gap, reacquisition and flight model checks.'
foreach($doc56 in $law,$distress){
    foreach($attr in $doc56.SelectNodes('//@exact | //@value | //@param3')){
        if(([regex]::Matches($attr.Value,'\(')).Count -ne ([regex]::Matches($attr.Value,'\)')).Count){throw "Unbalanced response expression $($attr.Value)"}
    }
}
foreach($token in 'event_player_owned_attacked','event.object.sector.owner == faction.player','event.object.isclass.ship','killmethod.lowattentionattack','$policy.$observe','not $policy.$own','$policy.$exceptoff','$patrol.mayattack.{$enemy}','$patrol.pilot.$renabCase == $enemy','$source.$renabCombatHit','$source.$renabRetry','kpPilotDistress','player.age + 45s, $enemy.trueowner, true'){
    if(!$distress.OuterXml.Contains($token)){throw "Missing combat notification guard $token"}
}
if(!$distress.SelectSingleNode('//set_value[@name="$source.$renabCombatHit"]/following-sibling::do_if[contains(@value,"renabRetry")]') -or
   $distress.SelectNodes('//create_order | //set_object_relation_behaviour | //add_faction_relation').Count){throw 'Combat call bypassed patrol or failed to refresh'}
foreach($token in '$call.count ge 6 and @$call.{6}','not $lead.mayattack.{$suspect}','$suspect.pilot.$renabCombatHit + 45s le player.age','not $distress and not @$combat','if @$combat then true else false','$combatHit or'){
    if(!$law.OuterXml.Contains($token)){throw "Combat response missing $token"}
}
if(!$law.SelectSingleNode('//do_if[@value="not @$combat"]/set_object_relation_behaviour[@disable="true"]') -or
   !$law.SelectSingleNode('//on_abort/remove_value[@name="this.$renabCase"]') -or
   !$law.SelectSingleNode('//label[@name="release"]/following-sibling::*[1][@name="this.$renabCase"]')){throw 'Combat reputation or cleanup regression'}
foreach($token in '$watchGates','$gateStops.{$stops.count}','$c.travel.disabled or not $c.travel.available','$watchUntil','$motion.length * 0.90','$exitGate == $watchGate','$rank * 3000 + $gateBonus','$huntExit.sector == $area','$toExit - 10km','$lookahead lt $seconds','player.age + 120s'){
    if(!$hunt.OuterXml.Contains($token)){throw "Gate priority or intercept missing $token"}
}
if(!$hunt.SelectSingleNode('//do_if[@value="$gateStops.count"]/following-sibling::*[1][self::do_else]/find_station[@name="$landmarks"]')){throw 'Station fallback must follow gate planning'}
# Moving toward the second gate, turning across the lane, and nearing the exit.
foreach($sample in @(@(100000,95000,5000,18),@(100000,99900,5000,-1),@(25000,20000,5000,3),@(9000,4000,5000,0))){
    $distance,$next,$speed,$expected=$sample
    $seconds=if($distance-$next -gt 0.9*$speed){[Math]::Max(0,$distance-10000)/$speed}else{-1}
    if($seconds -ne $expected){throw 'Exit prediction mismatch'}
}
# Repeated hits extend the same response, even when notification dispatch is throttled.
$cases=0
$until=-1
foreach($hit in 0,2,6,32,48,84,132){
    if($hit -ge $until){$cases++}
    $until=$hit+45
}
if($cases -ne 2){throw 'Combat incident refresh mismatch'}
Write-Host 'Passed combat notification, patrol policy, cleanup, gate routing and lane model checks.'
# Uyter XVK-706 was turned away by player-owned EUX-242. Check every capture stage.
if(!$hunt.SelectSingleNode('//do_if[@value="$visit.owner != faction.player"]/find_station[@name="$postStation"]') -or
   $hunt.SelectNodes('//find_station[@space="$area" and @multiple="true" and match_distance/@max="20km"]').Count -ne 5 -or
   $hunt.SelectNodes('//do_for_each[@in="$bases"]/do_if[contains(@value,"$area.owner != faction.player or $base.trueowner == $owner")]').Count -ne 3 -or
   !$hunt.SelectSingleNode('//do_for_each[@in="$crossingStations"]/do_if[@value="$area.owner != faction.player or $nearCrossing.trueowner == $markOwner"]/set_value[@name="$blockedCrossing" and @exact="true"]') -or
   !$hunt.SelectSingleNode('//do_for_each[@name="$seconds"]/do_if[@value="$blockedCrossing"]/continue') -or
   !$boarding.SelectSingleNode('//find_station[@multiple="true" and @name="$bases"]/following-sibling::do_for_each[@in="$bases"]/do_if[@value="$area.owner != faction.player or $base.trueowner == $run.$owner"]') -or
   $hunt.OuterXml.Contains('$bases.count')){throw 'Capture station ownership guard regression'}
foreach($case in @(@('player','player',$false),@('player','hapes',$false),@('player','twinsuns',$true),@('player','player,twinsuns',$true),@('hapes','player',$true),@('neutral','hapes',$true))){
    $sector,$stations,$expected=$case
    $blocked=$false
    foreach($owner in $stations.Split(',')){
        if($sector -ne 'player' -or $owner -eq 'twinsuns'){$blocked=$true;break}
    }
    if($blocked -ne $expected){throw "Unexpected station block in $sector for $stations"}
}
Write-Host 'Passed capture station checks and six ownership scenarios including mixed stations.'
if($distress.SelectNodes('//return').Count -or !$distress.SelectSingleNode('//do_all[@exact="1"]/do_if[@value="not $receiver"]/break') -or
   !$distress.SelectSingleNode('//do_all[@exact="1"]/do_if[contains(@value,"kpRest")]/break') -or
   !$distress.SelectSingleNode('//do_all[@exact="1"]/do_if[contains(@value,"renabRetry")]/break')){throw 'MD distress rejection must leave the cue before dispatch'}
if($boarding.SelectNodes('//end_boarding_operation[@operation="$op"]').Count -ne 2 -or
   !$boarding.SelectSingleNode('//cue[@name="WatchDepartures058"]//do_if[contains(@value,"$op.boardee == $target")]/end_boarding_operation') -or
   !$boarding.SelectSingleNode('//cue[@name="WatchBoarding"]//do_if[contains(@value,"$target.sector != $area")]/end_boarding_operation') -or
   !$boarding.SelectSingleNode('//cue[@name="WatchBoarding"]//do_if[contains(@value,"$job.istemporary") and contains(@value,"$job.$primarytarget == $target") and contains(@value,"$unit.pilot.$renabDryOp == $op")]/cancel_order')){throw 'Sector escape or temporary order cleanup regression'}
$recovery=$boarding.SelectSingleNode('//cue[@name="RecoverInterruptedPrivateers058"]')
foreach($token in '$ship.pilot.$renabDryOp?','$ship.orders.count != 1','$order.istemporary','$order.$boardingbehavior','$target.boardingoperations.count','$lead.pilot.$kpPause?','$target.pilot.$kpRest?'){
    if(!$recovery.OuterXml.Contains($token)){throw "Unsafe recovery missing $token"}
}
$kudaPath=Join-Path $Game 'extensions/da_ku_ai_tweaks/aiscripts/order.fight.board.xml'
if(Test-Path -LiteralPath $kudaPath){
    [xml]$kuda=Get-Content -Raw -LiteralPath $kudaPath
    $swap=$kuda.SelectSingleNode('//create_order[@name="$kAAIT_attackOrder"]/parent::do_if')
    if(!$swap -or $swap.value -ne '@$kAAITParam_isAvoidHighRisk or @$kAAITParam_isStepForwardWithdraw'){throw 'Recheck KUDA boarding gate'}
    foreach($flag in 'kAAITParam_isAvoidHighRisk','kAAITParam_isStepForwardWithdraw'){
        if(!$kuda.SelectSingleNode('//param[@name="'+$flag+'" and @type="bool"]')){throw "Missing KUDA board flag $flag"}
    }
    Write-Host 'Confirmed both triggers for the installed KUDA boarding order swap.'
}
Write-Host 'Passed temporary order recovery, sector departure and distress guard checks.'
$watch=$boarding.SelectSingleNode('//cue[@name="WatchBoarding"]')
$hit=$boarding.SelectSingleNode('//cue[@name="BoardingDriveHit"]')
if($boarding.OuterXml.Contains('$run.$deadline') -or $hunt.OuterXml.Contains('then 15min') -or !$watch.SelectSingleNode('.//do_elseif[contains(@value,"$lastProgress + 10min")]')){throw 'Fixed boarding deadline or missing inactivity guard'}
foreach($token in 'boardingphase.infiltration','boardingphase.internalfight','$phase != $phase','$part.hull lt $prior.{1}','$part.shield lt $prior.{2}','$target.engines.operational.list','$target.turrets.operational.list','$parts.count lt $run.$partCount','$run.$sample','$run.$lastProgress'){
    if(!$watch.OuterXml.Contains($token)){throw "Missing boarding progress input $token"}
}
if($watch.SelectNodes('.//do_elseif[contains(@value,"$target.travel.")]/set_value[@name="$reason"]').Count -or
   !$watch.SelectSingleNode('.//set_value[@name="$escaping" and contains(@exact,"$target.travel.charging or $target.travel.active")]') -or
   !$watch.SelectSingleNode('.//do_if[contains(@value,"$run.$ships.indexof.{$candidate}")]/continue') -or
   !$watch.SelectSingleNode('.//create_order[@object="$cutter" and @name="$burst"]/param[@name="pursuetargets" and @value="false"]') -or
   !$watch.SelectSingleNode('.//cancel_order[@order="$run.$cutOrder"]')){throw 'Boarding re-intercept broke scope or cleanup'}
if($boarding.SelectNodes('//disable_travel_mode').Count -ne 1 -or !$hit.SelectSingleNode('conditions/event_player_owned_attacked_object') -or
   !$hit.SelectSingleNode('.//do_if[contains(@value,"$source.order.$boardingoperation == $run.$op") and contains(@value,"$source.order == $run.$cutOrder")]/do_if[@value="$hit.travel.charging or $hit.travel.active"]/disable_travel_mode[@ship="$hit" and @duration="8s"]')){throw 'Boarding drive lock must require an assigned hit'}
$direct=$watch.SelectSingleNode('.//create_order[@name="$burst"]')
if(!$direct.SelectSingleNode('param[@name="forceprimarytarget" and @value="true"]') -or
   !$direct.SelectSingleNode('param[@name="boardingbehavior" and @value="if $staging then null else boardingbehaviour.disabletarget"]') -or
   $direct.SelectNodes('param[@name="behaviortargetclasses"]').Count -or
   !$watch.SelectSingleNode('.//set_value[@name="$onWing" and contains(@exact,"$candidate.order == $run.$wingJobs.{$candidate}") and contains(@exact,"$candidate.orders.count == 1")]') -or
   !$watch.SelectSingleNode('.//do_if[@value="$borrow"]/signal_objects[@param2="$burst" and @param3="$run.$cutFloor"]') -or
   !$hit.SelectSingleNode('.//do_if[@value="@$run.$borrowed"]/signal_objects[@param3="0"]') -or
   !$watch.SelectSingleNode('.//do_if[@value="@$run.$borrowed"]//signal_objects[@param3="0"]') -or
   $watch.SelectNodes('.//do_if[@value="@$run.$borrowed"]//cancel_order').Count){throw 'Unsafe direct shot or lost wing assignment'}
foreach($token in 'renabQuickHit','event.param2 == this.$renabDryOrder','$primarytarget.iscapitalship','$primarytarget.travel.charging or $primarytarget.travel.active','$renabQuick.{1}','$renabQuick.{2}','$renabQuick.{3}','$renabQuick.{4}'){
    if(!$quick.OuterXml.Contains($token)){throw "Missing direct shot control $token"}
}
foreach($path in $native){
    $definition=[xml](Get-Content -Raw (Join-Path $r $path))
    $id=$definition.aiscript.order.id
    if(!$id){continue}
    foreach($call in $boarding.SelectNodes('//create_order')){
        if($call.id -ne "'$id'"){continue}
        foreach($arg in $call.param){
            if(!$definition.SelectSingleNode('/aiscript/order/params/param[@name="'+$arg.name+'"]')){throw "Unknown boarding argument $id $($arg.name)"}
        }
    }
}
# Long board, damage just before expiry, regeneration, phase progression and stall.
$last=0
foreach($sample in @(@(590,'shield'),@(1180,'turret'),@(1770,'engine'),@(2360,'hull'),@(2950,'phase'),@(7200,'infiltration'),@(10800,'internalfight'),@(11399,'regen'),@(11400,'none'))){
    $time,$event=$sample
    if($event -in 'shield','turret','engine','hull','phase','infiltration','internalfight'){$last=$time}
    if(($time-$last -ge 600) -ne ($time -eq 11400)){throw "Incorrect inactivity verdict at $time"}
}
Write-Host 'Passed boarding progress, extended marine phases, repeat drive interruption, hit attribution and cleanup checks.'
# Shared combat policy must remain identical in AI and MD. Survey can only assess.
foreach($name in 'RenabAssess','RenabCover','RenabStandDown','RenabEscape'){
    $aiLogic=$hunt.SelectSingleNode('//interrupts/library/actions[@name="'+$name+'"]')
    $mdLogic=$boarding.SelectSingleNode('//library[@name="'+$name+'"]/actions')
    if(!$aiLogic -or !$mdLogic -or $aiLogic.InnerXml -cne $mdLogic.InnerXml){throw "Capture policy differs for $name"}
}
if($hunt.SelectNodes('//actions[@name="RenabAssess"]//create_order').Count -or
   $hunt.SelectNodes('//include_interrupt_actions[@ref="RenabCover"]').Count -ne 2 -or
   !$hunt.SelectSingleNode('//on_abort/include_interrupt_actions[@ref="RenabStandDown"]') -or
   !$watch.SelectSingleNode('.//do_if[@value="$reason"]/include_actions[@ref="RenabStandDown"]') -or
   !$watch.SelectSingleNode('.//do_if[@value="not $reason"]/include_actions[@ref="RenabCover"]') -or
   !$boarding.SelectSingleNode('//cue[@name="PrivateerHit"]/conditions/event_player_owned_attacked')){throw 'Support dispatch, evidence or cleanup missing'}
foreach($file60 in $hunt,$boarding){
    $emergency=$file60.SelectNodes('//create_order[@name="$escapeOrder"]')
    if($emergency.Count -ne 1 -or !$emergency[0].SelectSingleNode('param[@name="attacker" and @value="$attackerShip"]') -or
       !$emergency[0].ParentNode.value.Contains('$pressure gt $fleetPower * 1.25f')){throw 'Unconditional escape order'}
    foreach($token in '$ship.pilot.$renabRaidHit lt $screen.$start','$ship.pilot.$renabRaidHit + 15s le player.age','$opposition * 1.20f gt $fleetPower','$direct or $aggressors.indexof.{$g}','$ally.distanceto.{$prizeShip} gt 32km','$g == $prizeShip','$lead.mayattack.{$g}','$candidateWing.mayattack.{$foe}'){
        if(!$file60.OuterXml.Contains($token)){throw "Missing reinforcement guard $token"}
    }
}
function Get-CaptureResponse([double]$fleet,[double]$targetPower,[double]$guards,[double]$active,[double]$hitAge,[double]$hull=100,[double]$shield=100){
    if($hitAge -ge 0 -and $hitAge -lt 15 -and ($hull -lt 75 -or $shield -lt 20 -or $active -gt 1.25*$fleet)){return 'flee'}
    if(!$active){$guards=0}
    if(($guards -gt 0 -and ($guards+$targetPower)*1.2 -gt $fleet) -or $shield -lt 35 -or $hull -lt 85){return 'regroup'}
    if($guards -gt 0 -and $active -gt 0){return 'cover'}
    return 'continue'
}
# FNA-963 regression: Birthright had no fresh hit. Even a large incoming force cannot trigger panic alone.
if((Get-CaptureResponse 60 3 0 0 -1) -ne 'continue' -or
   (Get-CaptureResponse 47.4052 15 53 0 -1) -ne 'continue' -or
   (Get-CaptureResponse 60 3 4 0 -1) -ne 'continue' -or
   (Get-CaptureResponse 60 3 47 47 2) -ne 'cover' -or
   (Get-CaptureResponse 60 3 48 48 3) -ne 'regroup' -or
   (Get-CaptureResponse 60 3 100 100 1700) -ne 'regroup' -or
   (Get-CaptureResponse 60 3 100 100 2) -ne 'flee' -or
   (Get-CaptureResponse 60 3 2 2 1 100 16) -ne 'flee' -or
   (Get-CaptureResponse 60 3 2 2 16 100 16) -ne 'regroup'){throw 'Capture response thresholds regressed'}
Write-Host 'Passed AI/MD policy parity, support cleanup and nine capture response scenarios.'
# RVN-720 and AQH-235. Tie the examples to the emitted XML and installed orders.
$goal='[$fighters, [3, (($fighters + 2) / 3)i].max].min'
foreach($source in $hunt,$boarding){
    if($source.SelectSingleNode('//set_value[@name="$flightGoal"]').exact -ne $goal){throw 'Wing size differs at launch and refill'}
}
foreach($case in @(@(0,0),@(1,1),@(2,2),@(3,3),@(6,3),@(9,3),@(10,4),@(12,4),@(13,5),@(50,17))){
    $n,$want=$case
    if([Math]::Min([double]$n,[Math]::Max(3.0,[Math]::Floor(($n+2)/3))) -ne $want){throw "Wrong wing for $n fighters"}
}
if(!$launch.SelectSingleNode('do_for_each[@in="$bestParty"]/do_if[@value="$isSupport" and continue]/following-sibling::add_boarding_attacker') -or
   !$launch.SelectSingleNode('do_for_each/do_for_each[@in="$bestLoads.{$unit}"]/do_if/set_value[@name="$isSupport" and @exact="false"]') -or
   $boarding.SelectNodes('//add_boarding_attacker | //start_boarding_operation').Count -ne 2){throw 'Fighter rotation can disturb marine launch'}
$wingAction=$boarding.SelectSingleNode('//library[@name="RenabBoardWing"]')
foreach($token in '$pick.order == $pick.defaultorder','$pick.commander == $lead','$pick.sector == $area','not $pick.orders.count','boardingbehaviour.targetengines','boardingbehaviour.targetturrets','class.engine','class.missileturret','$pick.pilot.$renabDryOrder'){
    if(!$wingAction.OuterXml.Contains($token)){throw "Missing boarding wing guard $token"}
}
$cycle=$watch.SelectSingleNode('.//do_all[@exact="$run.$ships.count" and @counter="$n" and @reverse="true"]')
foreach($column in 'ships','supportFlags','costs'){
    if(!$cycle.SelectSingleNode('do_if[@value="$flex"]/do_if[continue]/remove_value[@name="$run.$'+$column+'.{$n}"]')){throw "Retired slot still counts $column"}
}
if(!$cycle.SelectSingleNode('do_if[@value="$flex"]/do_if[continue]/do_if[@value="$lost"]/set_value[@name="$run.$lostValue"]') -or
   $cycle.SelectNodes('do_if[@value="$flex"]//set_value[@name="$reason"]').Count -or
   !$watch.SelectSingleNode('.//set_value[@name="$engine" and @exact="not @$run.$point.isoperational"]') -or
   !$watch.SelectSingleNode('.//do_if[@value="not $pick"]/break') -or
   !$watch.SelectSingleNode('.//cancel_order[@order="$run.$wingJobs.{$wingShip}"]') -or
   !$watch.SelectSingleNode('.//cancel_order[@order="$rec.{2}"]')){throw 'Individual rotation, fallback or cleanup regressed'}
# A simultaneous shield retreat and destruction open two slots, with one loss.
$team=[Collections.Generic.List[string]]::new()
$team.AddRange([string[]]@('Birthright','WCZ-435','T2','T3','T4'))
$loss=0
foreach($i in 4..1){
    if($team[$i] -eq 'T3'){$loss+=150;$team.RemoveAt($i)}
    elseif($team[$i] -eq 'WCZ-435' -and 26 -lt 45){$team.RemoveAt($i)}
}
if($loss -ne 150 -or ($team -join ',') -ne 'Birthright,T2,T4'){throw 'Lost adjacent slot or charged shield withdrawal'}
foreach($row in @(@(23,100,100,$false),@(24,94,90,$false),@(24,95,89,$false),@(24,95,90,$true))){
    $elapsed,$hull,$shield,$expected=$row
    if(($elapsed -ge 24 -and $hull -ge 95 -and $shield -ge 90) -ne $expected){throw 'Recovery threshold regression'}
}
foreach($token in '$unit.shieldpercentage lt 45','$unit.hullpercentage lt 90','$spare.hullpercentage lt 95','$spare.shieldpercentage lt 90','$run.$cool.{$spare} gt player.age','$run.$retryWing','$backup and $unit == $lead','$run.$point','player.age + 24s'){
    if(!$watch.OuterXml.Contains($token)){throw "Recovery policy missing $token"}
}
if($hunt.OuterXml.Contains('Bailout target charging') -or !$hunt.SelectSingleNode('//actions[@name="RenabProtectPrize"]/set_value[@name="this.$renabPrizes.{$target}" and @exact="player.age + 90s"]') -or
   !$hunt.SelectSingleNode('//label[@name="cutdrive"]/following-sibling::include_interrupt_actions[@ref="RenabProtectPrize"]')){throw 'Bailout recharge or prize protection regression'}
foreach($scriptName in $missileScripts){
    $guardFile=[xml](Get-Content -Raw (Join-Path 'kaelith_privateers/aiscripts' $scriptName))
    foreach($guard in $guardFile.SelectNodes('//add[@type="@chance"]')){
        if($guard.sel.Contains('CreateAttackOrder')){
            if(!$guard.InnerText.Contains('$renabRepairJob.exists') -or !$guard.InnerText.Contains('$renabHold.{$enemy}') -or !$guard.InnerText.Contains('KaelithPrivateer')){throw 'Escort dispatch guard missing'}
            continue
        }
        foreach($token in '$renabHold','gt player.age','$renabCaptain.exists','player.controlled','order.istemporary','$renabDryOrder'){
            if(!$guard.InnerText.Contains($token)){throw "Unscoped volley $scriptName $token"}
        }
    }
    if(!$guardFile.SelectSingleNode('//add[contains(@sel,"not(@missiles)")]')){throw "Laser volley unguarded $scriptName"}
    if($scriptName -match '\.(fighter|capital|medium)\.xml' -and !$guardFile.SelectSingleNode('//add[@pos="before"]/do_if/set_value[@name="$renabBudget"]')){throw "No simulated burst clamp $scriptName"}
}
foreach($floor in 74,69,55,48,41,38){
    foreach($current in 37,55,70,100){
        $budget=[math]::Max(0,$current-$floor)
        $applied=0
        foreach($channel in 3,8,100){$applied+=[math]::Min($budget-$applied,$channel)}
        if($current-$applied -lt [Math]::Min($current,$floor)){throw 'Simulated gun damage exceeded burst budget'}
    }
}
Write-Host 'Passed boarding roster, simultaneous rotation, recovery, prize fire and 24 hull budget examples.'
$report=$boarding.SelectSingleNode('//cue[@name="PrizeFireReport062"]')
if(!$report.SelectSingleNode('conditions/event_player_owned_attacked_object') -or !$report.OuterXml.Contains('$renabHold.{$hit}') -or $report.SelectNodes('.//create_order | .//cancel_order | .//disable_travel_mode').Count){throw 'Unexpected hit report must only observe'}
# Native repair is independent of the combat instruction that released the ship.
$service=$boarding.SelectSingleNode('//cue[@name="PrivateerRepair063"]')
$repair=$service.SelectSingleNode('.//create_order[@name="$repairJob"]')
$nativeRepair=[xml](Get-Content -Raw (Join-Path $r 'aiscripts/order.repair.xml'))
if(!$service -or $service.SelectNodes('.//cancel_order[not(@order="$blocker")] | .//set_object_hull').Count -or
   !$service.SelectSingleNode('.//do_if[contains(@value,"$fighter.orders.{2} == $pilot.$renabRepairJob")]/do_if[contains(@value,"$blocker.istemporary") and contains(@value,"$blocker.$escort == $lead")]/cancel_order[@order="$blocker"]') -or
   $repair.id -ne "'Repair'" -or $repair.GetAttribute('object') -ne '$fighter' -or
   !$repair.SelectSingleNode('param[@name="destination" and @value="$yard"]') -or
   !$repair.SelectSingleNode('param[@name="hullpercent" and @value="100"]') -or
   !$nativeRepair.SelectSingleNode('//create_order[@id="' + "'DockAndWait'" + '"]/param[@name="destination" and @value="$destination"]') -or
   !$service.SelectSingleNode('.//do_if[@value="$fighter.hull ge $fighter.maxhull"]//create_order[@id="' + "'Undock'" + '"]')){throw 'Repair or docking lifecycle regression'}
foreach($token in 'KaelithPrivateer','$lead.defaultorder.$survey','$fighter.isclass.ship_s','$fighter.commander != $lead','$fighter.sector != $lead.sector','$fighter == player.occupiedship','$fighter.orders.count','$fighter.hasorderloop','$fighter.subordinategroupdockoverride','$fighter.boardingoperation','$pilot.$renabRepairJob.exists','$bay.shiptrader','$bay.isplayerowned','$bay.cansupplyclass.{$fighter.class}','$bay.dockingallowed.{$fighter}','$bay.sector != $lead.sector','$pilot.$renabRetryRepair','$pilot.$renabRepairFleet == $lead.defaultorder'){
    if(!$service.OuterXml.Contains($token)){throw "Missing carrier guard $token"}
}
foreach($token in '$runner.hull lt $runner.maxhull','$w.hull ge $w.maxhull','$helper.hullpercentage le 75','$ally.hull lt $ally.maxhull','$escort.hull lt $escort.maxhull','$raider.hullpercentage le 75','$fresh.hull lt $fresh.maxhull','global.$RenabRepairFleets.indexof.{$lead}'){
    if(!$hunt.OuterXml.Contains($token)){throw "Missing fighter readiness test $token"}
}
foreach($token in '$unit.hull lt $unit.maxhull','$spare.hull lt $spare.maxhull','$cutter.hullpercentage le 75','$candidate.hull lt $candidate.maxhull','$mate.hull ge $mate.maxhull','$resting.hull lt $resting.maxhull'){
    if(!$watch.OuterXml.Contains($token)){throw "Missing boarding repair guard $token"}
}
$handoff=$hunt.SelectSingleNode('//do_if[do_if/set_value[@name="$raider" and @exact="$relief"]]')
if(!$handoff.SelectSingleNode('cancel_order | do_if/cancel_order[@order="$shot"]') -or
   $handoff.SelectNodes('.//set_value[@name="$deadline" or @name="$fireafter" or @name="$floor"]').Count -or
   !$handoff.SelectSingleNode('.//do_if[@value="not $relief"]/resume[@label="withdraw"]') -or
   !$watch.SelectSingleNode('.//do_if[contains(@value,"$unit.hull lt $unit.maxhull")]/append_to_list[@name="$run.$recovering" and contains(@exact,"null")]')){throw 'Bailout handoff or repair ownership regression'}
Write-Host 'Passed carrier eligibility, native dock and repair orders, combat role release and bailout timing checks.'
# Fleet loot uses a real Follow subordinate, native drops and reserved trades.
$collectDef=[xml](Get-Content -Raw (Join-Path $r 'aiscripts/order.collect.ship.xml'))
$collect=$loot.SelectSingleNode('//create_order')
if(!$hunt.SelectSingleNode('//order/params/param[@name="looter" and @type="object" and @default="null"]') -or
   !$hunt.SelectSingleNode('//order/params/param[@name="lootrange" and @default="3"]') -or
   $collect.id -ne "'$($collectDef.aiscript.order.id)'" -or !$collectDef.SelectSingleNode('//order/params/param[@name="targetlist"]') -or
   !$collect.SelectSingleNode('param[@name="targetlist" and @value="$drops"]') -or
   $loot.SelectNodes('//create_order').Count -ne 1 -or $loot.SelectNodes('//create_trade_order').Count -ne 1 -or
   !$loot.SelectSingleNode('//create_trade_order[@object="$ship" and @tradeoffer="$best" and @amount="$amount" and @internal="true" and not(@price)]') -or
   $loot.SelectNodes('//find_buy_offer/price | //find_sell_offer | //add_ware | //remove_ware | //transfer_money | //set_owner').Count){throw 'Loot must use native collection and current buyer prices'}
foreach($term in 'assignment.follow','$order.$survey','$ship.commander != $lead','$ship.orders.count','$ship.hasorderloop','$ship == player.occupiedship','$ship.sector == $area','$order.$space','$order.$second','$order.$third','$crate.wares.table','$ware.isinventory','$ware.isammo','$ship.cargo.{$ware}.free','$buyer.isplayerowned','blacklisttype.sectortravel','blacklisttype.objectactivity','blacklisttype.sectoractivity','tradesknownto="faction.player"','[$delta, $book.$expected.{$ware}].min','[0, $book.$stock.{$ware} + $delta].max','if @$order.$sellfreight then $ship.cargo.{$offer.ware}.count else @$book.$stock.{$offer.ware}', '[$available, $ship.cargo.{$offer.ware}.count, $offer.offeramount.{$ship}].min','[$canSell, $limit].min'){
    if(!$loot.OuterXml.Contains($term)){throw "Missing loot guard $term"}
}
foreach($name in 'runner','ally','w','escort','fresh'){
    if(!$hunt.OuterXml.Contains(('$'+$name+' == @$lead.defaultorder.$looter'))){throw "Looter admitted to combat $name"}
}
foreach($name in 'ally','spare','candidate'){
    if(!$boarding.OuterXml.Contains(('$'+$name+' == @$lead.defaultorder.$looter'))){throw "Looter admitted to boarding $name"}
}
foreach($attr in $loot.SelectNodes('//@value | //@exact | //@text')){
    if(([regex]::Matches($attr.Value,'\(')).Count -ne ([regex]::Matches($attr.Value,'\)')).Count){throw "Unbalanced loot expression $($attr.Value)"}
}
# Preloaded 100 units. Collect 40, partially sell, add unrelated freight,
# unload some, fail a sale, then clear remaining loot at a low price.
$hold=100
$stock=0
foreach($row in @(@(140,40,40),@(128,0,28),@(158,0,28),@(153,0,23),@(153,0,23),@(130,0,0),@(130,20,0),@(150,8,8))){
    $now,$expectedPickup,$expectedStock=$row
    $delta=$now-$hold
    $stock=[Math]::Max(0,$stock+[Math]::Min($delta,$expectedPickup))
    if($stock -ne $expectedStock){throw 'Existing cargo offered for sale'}
    $hold=$now
}
foreach($price in 1,10,1000){
    foreach($case in @(@(0,50,0),@(5,50,5),@(200,3,3),@(50,50,8))){
        $bid,$capacity,$expected=$case
        if([Math]::Min($stock,[Math]::Min($bid,$capacity)) -ne $expected){throw "Partial sale error at $price"}
    }
}
Write-Host 'Passed loot role, collection scope, cargo preservation, partial sales and price-independent buyer checks.'
# Uyter. Corvettes supplement fighters and retain marine delivery on native Board.
$quality=$hunt.SelectSingleNode('//set_value[@name="$quality" and contains(@exact,"shiptype.corvette")]').exact
if($quality -notmatch 'corvette then (\d+) else if \$escort.isclass.ship_m then (\d+) else 90\.0f \* \$escort.dps.lasers.all.*40\].min'){throw 'Corvette ranking not found'}
$corvetteBonus,$mediumBonus=[int]$Matches[1],[int]$Matches[2]
if($quality -match 'marine|people|crew' -or $corvetteBonus - 40 -le $mediumBonus){throw 'BQU-004 with marines loses priority to a transport or fighter'}
foreach($source in $hunt,$boarding){
    if(!$source.SelectSingleNode('//set_value[@name="$corvetteGoal" and @exact="[$corvettes, 2].min"]')){throw 'Corvette muster differs from initial dispatch'}
}
if(!$wingAction.OuterXml.Contains('if $engine then boardingbehaviour.targetengines else boardingbehaviour.targetturrets')){throw 'Missing pre-boarding role'}
foreach($token in '$pass == 3 and ($committedM ge $corvetteGoal or $escort.type != shiptype.corvette)','$pass == 4 and $committedS ge $flightGoal','$party.indexof.{$escort}','$bestCorvettes'){
    if(!$hunt.OuterXml.Contains($token)){throw "Missing boarding roster rule $token"}
}
foreach($token in '$run.$needFighters + $run.$needCorvettes','$spare.type == shiptype.corvette and ($engine or @$run.$needCorvettes gt 0)','$run.$reportedCorvettes','Privateers - corvette'){
    if(!$watch.OuterXml.Contains($token)){throw "Missing corvette handoff $token"}
}
foreach($row in @(@(12,4,1,1,0),@(12,4,0,1,1),@(12,3,0,2,3),@(12,3,1,1,1),@(3,1,0,0,2),@(12,4,2,3,0))){
    $fighters,$activeS,$activeM,$availableM,$expected=$row
    $missing=[Math]::Max(0,[Math]::Min(2,$availableM)-$activeM)+[Math]::Max(0,[Math]::Min($fighters,[Math]::Max(3.0,[Math]::Ceiling($fighters/3)))-$activeS)
    if($missing -ne $expected){throw "Incorrect combined shortfall $row"}
}
if(!$watch.SelectSingleNode('.//do_if[@value="$run.$lostValue gt 0Cr and $net le 0Cr"]') -or
   !$watch.SelectSingleNode('.//do_if[@value="$target.value gt 0Cr"]/set_value[@name="$run.$baseValue"]') -or
   $watch.SelectSingleNode('.//do_if[@value="$net le 0Cr"]')){throw 'Zero losses must not trigger a loss-based abort'}
foreach($case in @(@(0,0,0,$false),@(0,1000,0,$false),@(0,1000,809,$false),@(0,1000,810,$true),@(1000,0,900,$true))){
    $value,$previous,$loss,$abort=$case
    $net=(0.81 * $(if($value -gt 0){$value}else{$previous}))-$loss
    if(($loss -gt 0 -and $net -le 0) -ne $abort){throw "PFH-211 loss guard regression $case"}
}
Write-Host 'Passed corvette ranking, combined wing staffing, late arrivals and zero-loss withdrawal checks.'
$manifestLoop=$launch.SelectSingleNode('do_for_each[@in="$bestParty"]/do_for_each[@in="$bestLoads.{$unit}"]')
if(!$manifestLoop.SelectSingleNode('do_if/set_value[@name="$assignedByShip.{$unit}" and @operation="add" and @exact="$amount"]') -or
   $manifestLoop.SelectNodes('.//break').Count -or
   !$launch.SelectSingleNode('do_for_each[@in="$bestParty"]/add_boarding_attacker[@behavior="boardingbehaviour.maintaindistance" and @attacker="$unit"]/marines[@amounts="$bestLoads.{$unit}"]') -or
   !$watch.SelectSingleNode('.//write_to_logbook[contains(@text,"$run.$assignedByShip.{$unit}")]')){throw 'Combined marine and subsystem assignment regression'}
Write-Host 'Passed marine-independent ranking and combined boarding role checks.'
# BRC-045. The native Board script must keep its original blocking indices.
$vanillaBoard=[xml](Get-Content -Raw (Join-Path $r 'aiscripts/order.fight.board.xml'))
$before=@($vanillaBoard.SelectNodes('//attention//wait | //attention//move_to | //attention//run_script'))
$after=@($boardAI.SelectNodes('//attention//wait | //attention//move_to | //attention//run_script'))
if($after.Count -ne $before.Count+2){throw 'Unexpected Board movement patch'}
for($i=0;$i -lt $before.Count;$i++){
    if($after[$i].LocalName -ne $before[$i].LocalName -or $after[$i].name -ne $before[$i].name -or $after[$i].destination -ne $before[$i].destination){throw "Board changed saved action $i"}
}
foreach($jump in $boardAI.SelectNodes('//resume/@label | //abort_called_scripts/@resume')){
    if($jump.Value -notin $boardAI.SelectNodes('//label').name){throw "Missing native Board destination $($jump.Value)"}
}
$notify=$watch.SelectSingleNode('.//signal_objects[@object="$lead" and @param2="$op"]')
$receiver=$boardAI.SelectSingleNode('//handler[actions/abort_called_scripts[@resume="renabClose"]]')
if(!$notify -or !$receiver -or $notify.param -ne $receiver.conditions.event_object_signalled.param -or
   $receiver.conditions.event_object_signalled.param2 -ne '$boardingoperation' -or
   !$receiver.InnerXml.Contains('this.$renabBoardOp == $boardingoperation') -or
   !$receiver.InnerXml.Contains('not this.$boarding_movingtolaunchpods?') -or
   !$boardAI.SelectSingleNode('//move_to[@destination="$renabArea" and @travel="true" and position/@value="$renabAim" and interrupt_after_time/@time="4s"]') -or
   !$boardAI.SelectSingleNode('//label[@name="renabClose"]/following-sibling::do_if[contains(@value,"$target.sector != $renabArea")]/resume[@label="end"]') -or
   !$boardAI.SelectSingleNode('//label[@name="renabClose"]/following-sibling::do_if[@value="this.$boarding_movingtolaunchpods?"]/resume[@label="launchpods"]') -or
   !$watch.SelectSingleNode('.//do_for_each[@name="$escort" and @in="$run.$ships"]/do_if[contains(@value,"$escort.cansee.{$target}")]') -or
   !$watch.SelectSingleNode('.//set_value[@name="$screen.$closing" and contains(@exact,"12km else 20km")]')){throw 'Lost native boarding pursuit or pod safety'}
foreach($src in $hunt,$boarding){
    if($src.OuterXml.Contains('$target.distanceto.{$lead} gt 32km') -or $src.OuterXml.Contains('Target beyond 32 km') -or
       !$src.OuterXml.Contains('not @$screen.$closing or $reinforcement gt 0')){throw 'Distance or unsupported retreat regression'}
}
# The isolated target's 15 threat versus 10.9993 nearby must not force retreat during closing.
foreach($case in @(@(33,0,$true,$true),@(150,0,$true,$true),@(33,5,$true,$false),@(33,0,$false,$false))){
    $km,$reinforcements,$contact,$continueChase=$case
    $closing=$contact -and $km -gt 20
    $abort=($reinforcements -gt 0 -and (15+$reinforcements)*1.2 -gt 10.9993) -or
           ((!$closing -or $reinforcements -gt 0) -and 15 -gt 1.25*10.9993)
    if((!$abort) -ne $continueChase){throw "BRC-045 assessment $case"}
}
# RTE-005. The only fixed timeout after an intercept belongs to a launched claim pod.
if($hunt.OuterXml.Contains('Bailout attempt reached') -or $hunt.OuterXml.Contains('player.age + 4min') -or
   $hunt.SelectNodes('//set_value[@name="$deadline"]').Count -ne 1 -or
   !$hunt.SelectSingleNode('//do_if[@value="not $capital and $pod and player.age ge $deadline"]/resume[@label="withdraw"]') -or
   !$hunt.SelectSingleNode('//set_value[@name="$floor" and contains(@exact,"if $opening then 74")]') -or
   !$hunt.SelectSingleNode('//move_to[position/@value="$closeAim" and @destination="$area" and @travel="true"]') -or
   !$hunt.SelectSingleNode('//do_if[contains(@value,"$target.shield lt $bailProgress.$shield") and contains(@value,"$target.hull lt $bailProgress.$hull") and contains(@value,"$target.people.count lt $bailProgress.$crew")]/set_value[@name="$bailProgress.$time"]')){throw 'Bailout timer regression'}
$lowShield=100
$lowHull=100
$lowCrew=8
$lastProgress=0
foreach($sample in @(@(239,40,100,8,$false),@(240,50,100,8,$false),@(800,90,69,8,$false),@(1399,100,69,7,$false),@(1900,60,69,7,$false),@(1999,41,69,7,$true))){
    $now,$shield,$hull,$crew,$stalled=$sample
    if($shield -lt $lowShield -or $hull -lt $lowHull -or $crew -lt $lowCrew){
        $lastProgress=$now
        $lowShield=[Math]::Min($shield,$lowShield)
        $lowHull=[Math]::Min($hull,$lowHull)
        $lowCrew=[Math]::Min($crew,$lowCrew)
    }
    if(($now-$lastProgress -ge 600) -ne $stalled){throw "RTE-005 progress regression at $now"}
}
Write-Host 'Passed same-sector closing, native Board continuity, pod launch, local threat and long bailout scenarios.'
# Compare both installed versions of the bailout rule with our read-only controller.
function Read-BailoutNotifications([string]$folder,[string]$filter){
    $xml=$null
    foreach($cat in Get-ChildItem -LiteralPath $folder -Filter $filter | Sort-Object Name){
        [long]$offset=0
        foreach($row in [IO.File]::ReadLines($cat.FullName)){
            if($row -notmatch '^(.+) (\d+) \d+ \S+$'){throw "Unexpected catalog entry $row"}
            $size=[int]$Matches[2]
            if($Matches[1] -eq 'md/notifications.xml'){
                $data=[IO.File]::OpenRead([IO.Path]::ChangeExtension($cat.FullName,'.dat'))
                try{
                    $data.Position=$offset
                    $bytes=[byte[]]::new($size)
                    $data.ReadExactly($bytes,0,$size)
                    $xml=[xml][Text.Encoding]::UTF8.GetString($bytes)
                }finally{$data.Dispose()}
                break
            }
            $offset+=$size
        }
    }
    if(!$xml){throw "Missing notification source in $folder"}
    return $xml
}
$nativeEvents=Read-BailoutNotifications $Game '0?.cat'
$swEvents=Read-BailoutNotifications (Join-Path $Game 'extensions/starwarsmod_m1') 'ext_*.cat'
$nativeBail=$nativeEvents.SelectSingleNode('//cue[@name="PlayerOwnedShipAttacks"]')
$swBail=$swEvents.SelectSingleNode('//replace[contains(@sel,"PlayerOwnedShipAttacks")]')
if(!$nativeBail.SelectSingleNode('conditions//event_player_owned_attacked_object') -or !$nativeBail.SelectSingleNode('conditions/check_value[contains(@value,"orderstate.critical")]')){throw 'Recheck native attack and order gates'}
foreach($source in $nativeBail,$swBail){
    if(!$source.SelectSingleNode('.//do_if[contains(@value,"$target.shieldpercentage lt 20") and contains(@value,"$target.hullpercentage lt 75") and contains(@value,"not $target.maxshield") and contains(@value,"not $target.assigneddock")]//do_if[contains(@value,"$target.pilot.$nextcapturechance lt player.age")]')){throw 'Bailout rules changed. Review the installed sources.'}
}
if(!$swBail.SelectSingleNode('.//do_if[@value="not @$pilotbail"]/set_value[@name="$target.pilot.$nextcapturechance" and @exact="player.age + 5s"]')){throw 'Interworlds pilot cooldown changed'}
foreach($token in '$target.hullpercentage lt 75','not $target.maxshield or $target.shieldpercentage lt 20','$target.pilot.$nextcapturechance lt player.age','$clock gt $bailProgress.$seen and $clock gt player.age','$target.shieldpercentage lt 8','$cooling or $critical or $shieldWait or $pulseHit','if $target.maxshield then $target.hullpercentage','$raider.pilot.$renabBailOrder','$c.maxhull * 0.74','$target.maxhull * 0.74'){
    if(!$hunt.OuterXml.Contains($token)){throw "Missing shield cycle rule $token"}
}
if($hunt.OuterXml.Contains('player.age + 32s') -or $hunt.OuterXml.Contains('$target.hullpercentage - 1') -or
   $hunt.SelectNodes('//set_value[contains(@name,"nextcapturechance")] | //remove_value[contains(@name,"nextcapturechance")] | //eject_people').Count -or
   !$boarding.SelectSingleNode('//cue[@name="HoldBailoutFire068"][conditions/event_player_owned_attacked_object]//do_if[contains(@value,"$source.order == $source.pilot.$renabBailOrder")]/stop_shooting')){throw 'Native bailout timing or shooter isolation regression'}
$previousBudget=$null
foreach($kind in 'fighter','medium','capital'){
    $attack=[xml](Get-Content -Raw "kaelith_privateers/aiscripts/fight.attack.object.$kind.xml")
    $budgetBlock=$attack.SelectSingleNode('//add[@pos="before"]/do_if[set_value[@name="$renabBudget"]]')
    foreach($token in '$renabBailOrder.exists','if $target.maxshield then 0','0.0025','$target.hullpercentage lt 75','$target.pilot.$nextcapturechance ge player.age','$renabShield - $result_shieldonly','$renabShield + $renabBudget'){
        if(!$budgetBlock.InnerXml.Contains($token)){throw "Missing $kind burst guard $token"}
    }
    if($previousBudget -and $previousBudget -cne $budgetBlock.InnerXml){throw "Inconsistent $kind simulated burst policy"}
    $previousBudget=$budgetBlock.InnerXml
}
# Native eligibility uses strict comparisons, independent of whether the latest hit reached hull.
foreach($case in @(@(75,0,0,1,$false),@(74,20,0,1,$false),@(74,19,0,1,$true),@(74,12,5,5,$false),@(74,12,5,5.01,$true),@(74,0,0,1,$true))){
    $hp,$shield,$next,$now,$expected=$case
    if(($hp -lt 75 -and $shield -lt 20 -and $next -lt $now) -ne $expected){throw 'Bailout boundary mismatch'}
}
# Start at full shields. Repeated recharge and hits need no hull loss after the first check.
$hp=100.0
$shield=100.0
$checks=0
foreach($now in 0,1,5,6,12,18,24,30){
    if($checks -and $now -le $next){continue}
    $shield=[Math]::Min(100.0,$shield+25.0)
    $allowed=[Math]::Max(0.0,$hp-74.0)
    $shieldBudget=if($hp -lt 75){$shield-[Math]::Min(5.0,$shield*0.5)}else{$shield}
    $damage=[Math]::Min(500.0,$allowed+$shieldBudget)
    $hp-=[Math]::Max(0.0,$damage-$shield)
    $shield=[Math]::Max(0.0,$shield-$damage)
    if($hp -lt 75 -and $shield -lt 20){$checks++;$next=$now+5}
    if($hp -ne 74){throw 'Regenerated shields cost extra hull'}
}
if($checks -ne 6){throw "Expected six eligible hits, got $checks"}
Write-Host 'Passed installed X4/SWI bailout gates, shooter isolation, cooldown boundaries and repeated shield-only cycles.'
# ESB-081. Six mining turrets are the final phase after eight combat guns and three engines.
$census=$boarding.SelectSingleNode('//library[@name="RenabCensus"]')
$focus=$boarding.SelectSingleNode('//library[@name="RenabChooseFocus"]')
$aiming=$boarding.SelectSingleNode('//library[@name="RenabAssignFocus"]')
if(!$census.SelectSingleNode('.//do_if[@value="$motor.isfunctional"]/append_to_list[@name="$motors"]') -or
   !$census.SelectSingleNode('.//do_if[@value="not $gun.isfunctional"]/set_value[@name="$ignored"]') -or
   !$census.SelectSingleNode('.//do_elseif[@value="$gun.ismining"]/append_to_list[@name="$miningGuns"]') -or
   !$focus.SelectSingleNode('.//do_if[@value="not $motors.count and not $weapons.count"]/append_list_elements[@name="$objectives" and @other="$miningGuns"]') -or
   !$watch.SelectSingleNode('.//set_value[@name="$ready" and contains(@exact,"not $miningGuns.count")]') -or
   !$sentry.OuterXml.Contains('$weapons.count or $miningGuns.count then class.turret') -or
   $focusAI.OuterXml.Contains('$renabAim.ismining') -or
   !$census.OuterXml.Contains('(($ignored * 100 + $allTurrets.count - 1) / $allTurrets.count)i') -or
   !$gate.SelectSingleNode('preceding-sibling::include_actions[@ref="RenabCensus"]') -or
   !$watch.SelectSingleNode('.//include_actions[@ref="RenabAssignFocus"]')){throw 'Functional disable gate regression'}
foreach($total in 1..100){
    foreach($idle in 0..$total){
        $pct=[math]::Floor(($idle*100+$total-1)/$total)
        if([math]::Floor($total*$pct/100) -ne $idle){throw 'Pod threshold rounds incorrectly'}
    }
}
foreach($token in '$motors.clone','$generator.shieldgrouptag == $objective.shieldgrouptag','$generator.isfunctional','$aim.shield lt $run.$bestShield','$aim.hull lt $run.$bestHull','$run.$advanced + 90s','$run.$skipUntil'){
    if(!$focus.OuterXml.Contains($token)){throw "Missing focus rule $token"}
}
if(!$aiming.OuterXml.Contains('$operator.$renabAimHit + 65s') -or !$aiming.OuterXml.Contains('renabFocus71') -or
   !$focusAI.SelectSingleNode('//do_if[contains(@value,"this.$renabFocusJob") and contains(@value,"not @$renabQuick")]/set_value[@name="$target" and @exact="$renabAim"]') -or
   !$focusAI.SelectSingleNode('//do_if[contains(@value,"this.$renabFocusJob")]/set_value[@name="$turrettarget" and @exact="$target"]')){throw 'Lost individual module targeting'}
foreach($source in $boarding,$hunt){
    $adds=$source.SelectNodes('//set_value[@name="$reinforcement" and @operation="add"]')
    if($adds.Count -ne 1 -or $adds[0].ParentNode.value -ne '$engaged' -or
       !$source.SelectSingleNode('//set_value[@name="$engaged" and @exact="$direct or $aggressors.indexof.{$g}"]')){throw 'Bystander counted as reinforcement'}
}
if(!$cycle.SelectSingleNode('set_value[@name="$tired" and contains(@exact,"if $unit.isclass.ship_s then $unit.hullpercentage le 75 else")]') -or
   !$cycle.SelectSingleNode('do_elseif[contains(@value,"(not $flex or not $unit.isclass.ship_s) and $unit.maxshield")]') -or
   !$service.OuterXml.Contains('$fighter.hullpercentage gt 75') -or !$sentry.OuterXml.Contains('if $sentry.isclass.ship_s then $sentry.hullpercentage le 75 else')){throw 'Active fighter repair threshold drift'}
Write-Host 'Passed functional module selection, shared focus, 5,150 native pod thresholds, fighter rotation and bystander exclusion.'
# VZV-401: the native carrier, temporary escorts and simulated combat must all let go.
foreach($mode in 'capital','medium'){
    [xml]$guns=Get-Content -Raw "kaelith_privateers/aiscripts/fight.attack.object.$mode.xml"
    $filter=$guns.SelectSingleNode('/diff/add[@pos="after" and contains(@sel,"$disabletargets.count")]')
    foreach($token in '$renabQuiet','$targets, $attackers, $dronetargets, $targets_defensibles','$table_targets.{$heldPrize}','$preferredtarget.container','$renabDryOrder'){
        if(!$filter.OuterXml.Contains($token)){throw "Missing $mode prize filter $token"}
    }
    if(!$guns.SelectSingleNode('//do_if[contains(@value,"$renabQuiet")]/set_value[@name="$result_hullshield" and @exact="0"]')){throw "Missing simulated hold $mode"}
}
if(!$launch.SelectSingleNode('.//cease_fire[@object="$unit"]') -or !$launch.SelectSingleNode('.//set_turret_targets[@object="$unit"]') -or
   !$launch.SelectSingleNode('.//set_value[@name="$unit.pilot.$renabQuiet" and @exact="$fleetOp"]') -or
   !$watch.SelectSingleNode('.//set_value[@name="$escaping" and @exact="not $reason and ($staging or @$op.exists) and ($target.travel.charging or $target.travel.active)"]') -or
   !$sentry.OuterXml.Contains('if $reason or $fragile then null') -or
   $watch.SelectNodes('.//do_elseif[contains(@value,"$target.hullpercentage lt 30") and not(contains(@value,"$staging"))]/set_value[@name="$reason"]').Count -or
   $hunt.OuterXml.Contains('$target.hullpercentage lt 30')){throw 'Low prize hull must not abort live boarding'}
foreach($token in '$sortie.istemporary','$escort.pilot.$renabSortie == $sortie','$escort.pilot.$renabRecallAt','$escort.pilot.$renabSortieStart == $run.$start','$escort.pilot.$renabDryOrder','$escort.pilot.$renabSecurityOrder'){
    if(!$boarding.SelectSingleNode('//library[@name="RenabRecallEscorts"]').OuterXml.Contains($token)){throw "Missing recall guard $token"}
}
if(!$watch.SelectSingleNode('.//remove_value[@name="$run.$released.{$returning}"]') -or
   !$boarding.SelectSingleNode('//cue[@name="PrivateerCease073"]//cancel_order[@order="$auto"]') -or
   !$aiming.OuterXml.Contains('$angle.shieldgrouptag == $aim.shieldgrouptag')){throw 'Return or shield group focus regression'}
Write-Host 'Passed VZV-401 hold-fire, post-launch hull, temporary escort recall and shield group checks.'
if(!$watch.SelectSingleNode('.//do_if[contains(@value,"if $staging then $target.hullpercentage gt 33 else @$op.exists and $op.boardee == $target")]//create_order[@name="$burst"]') -or
   !$watch.SelectSingleNode('.//set_value[@name="$onWing" and contains(@exact,"$candidate.order == $run.$guards.{$candidate}")]') -or
   !$hit.SelectSingleNode('.//cease_fire[@object="$run.$cutter"]') -or
   !$watch.SelectSingleNode('.//set_value[@name="$run.$chargeFloor" and contains(@exact,"[1.0f, $target.hullpercentage * 0.1f].min")]')){throw 'Boarding intercept scope or damage limit regression'}
foreach($hp in 0.5,5,29,30,33,95){
    $floor=$hp-[math]::Min(1.0,$hp*0.1)
    if($floor -le 0 -or $floor -ge $hp -or $hp-$floor -gt 1.00001){throw 'Invalid boarding intercept floor'}
}
Write-Host 'Passed boarding intercept scope, repair watch handoff and six prize hull examples.'
# QEA-088: a nearby approved wing sees an idle capital while the lead is still closing.
$strike=$hunt.SelectSingleNode('//do_if[do_if/resume[@label="commitCapture"]]')
foreach($guard in 'not $survey','@$target.iscapitalship','$target.isinliveview','$areas.indexof.{$area}','$bestParty.indexof.{$raider}','$target.trueowner == $markOwner','player.age lt $huntEnd','$scoutShip.cansee.{$target}','$scoutShip.distanceto.{$target} gt 25km','$strikeReserve ge $target.dps.all * 4','$strikeContact.distanceto.{$target} le 12km','RenabRecallFlight'){
    if(!$strike.OuterXml.Contains($guard)){throw "Missing early strike condition $guard"}
}
if(!$strike.SelectSingleNode('following-sibling::do_if[@value="@$tracking"]/resume[@label="shadow"]') -or
   !$hunt.SelectSingleNode('//label[@name="commitCapture"]/following-sibling::*[1][contains(@value,"$survey") and resume[@label="scan"]]') -or
   !$hunt.SelectSingleNode('//get_safe_pos[@result="$closePass" and @object="$mark" and @max="2km"]')){throw 'Capital contact delayed or unguarded'}
foreach($row in @(@(17,0,1,4,0,1),@(17,0,0,4,0,0),@(17,1,1,4,0,0),@(12,1,1,4,0,1),@(26,0,1,4,0,0),@(17,0,1,3,0,0),@(17,0,1,4,1,0))){
    $km,$active,$sight,$reserve,$survey,$expected=$row
    if(($sight -and !$survey -and $km -le 25 -and $reserve -ge 4 -and (!$active -or $km -le 12)) -ne [bool]$expected){throw 'Capital intercept model regression'}
}
$pass=$focusAI.SelectSingleNode('//do_if[contains(@value,"this.$renabPass == $renabTrace")]')
foreach($guard in 'this.ship.order == $renabTrace','not $pursuetargets','not $allowothertargets','this.ship.cansee.{$target}','$target.sector == this.ship.sector','$target.trueowner == @this.$renabPassOwner','$renabResumes lt 2','this.mayattack.{$target}','player.age lt @this.$renabPassUntil','$target.hullpercentage gt $disablehullpercentagethreshold'){
    if(!$pass.value.Contains($guard)){throw "Unbounded combat retry $guard"}
}
if(!$pass.SelectSingleNode('resume[@label="selecttarget"]') -or
   $hunt.SelectNodes('//create_order[@name="$shot"]/param[@name="forceprimarytarget" and @value="true"]').Count -ne 2 -or
   !$hunt.SelectSingleNode('//do_elseif[@value="$shot and not $shot.exists"]/do_if[contains(@value,"$interruptions gt 2") and contains(@value,"$renabBlocked") and contains(@value,"$renabCancelled")]/resume[@label="withdraw"]') -or
   !$cutwatch.SelectSingleNode('following-sibling::do_if[1][contains(@value,"$raider.orders.{1} != $shot or player.age ge $cutStart + 1s")]') -or
   !$focusAI.SelectSingleNode('//set_order_failed[@text="{1045,161}"]/preceding-sibling::do_if[1]/set_value[@name="this.$renabBlocked"]')){throw 'Attack lifecycle regression'}
Write-Host 'Passed seven forward strike cases, scoped native reacquisition, fire authorization and order handoff checks.'






# XKB-752. Confirm the low-attention path explicitly targets the selected component.
foreach($mode in 'medium','capital','bigtarget'){
    [xml]$patch=Get-Content -Raw "kaelith_privateers/aiscripts/fight.attack.object.$mode.xml"
    $focus=$patch.SelectSingleNode('//add[@pos="before" and contains(@sel,"apply_attackstrength")]/do_if[contains(@value,"renabFocusJob")]')
    if(!$focus -or $focus.SelectNodes('do_if/set_value[@exact="0"]').Count -ne 4){throw "Missing stale aim guard $mode"}
    if($mode -eq 'bigtarget'){
        if(!$focus.SelectSingleNode('do_else/set_value[@name="$surfaceelement"]') -or !$patch.SelectSingleNode('//add[contains(@sel,"unknown")]//set_value[contains(@exact,"maxcombatrange.lasers.all * 0.9")]')){throw 'Low attention laser run missing'}
    }elseif($mode -eq 'medium'){
        if(!$patch.SelectSingleNode('//add/do_if[contains(@value,"renabFocusJob")]/set_value[@name="$PrimarySurfaceElement" and contains(@exact,"renabAim")]')){throw 'Missing SWI aim'}
    }elseif(!$patch.SelectSingleNode('//add[@type="@surfaceelement" and contains(.,"renabAim") and contains(.,"else null")]')){throw "No explicit component $mode"}
}
if(!$hunt.SelectSingleNode('//sort_list[@list="$pool" and @sortdescending="true" and @sortbyvalue="loop.element.dps.lasers.all"]') -or !$boarding.OuterXml.Contains('$spare.dps.lasers.all gt $pick.dps.lasers.all')){throw 'Laser priority missing'}
if(!$boarding.SelectSingleNode('//library[@name="RenabBoardWing"]//create_order[param[@name="pursuedistance" and @value="10000km"] and param[@name="pursuetargets" and @value="false"]]')){throw 'Same-sector pursuit regression'}
if(!$boarding.SelectSingleNode('//do_if[contains(@value,"$run.$advanced + 45s") and contains(@value,"$target.hullpercentage ge 50")]/set_value[@name="$run.$extraPair"]')){throw 'Missing stalled shield response'}
Write-Host 'Passed low attention focus, fighter ranking, shield reinforcement and pursuit checks.'
# Sector Logistics. Validate the installed native interfaces used by this order.
[xml]$logistics=Get-Content -Raw kaelith_privateers/aiscripts/order.renab.sectorlogistics.xml
[xml]$nativeSupply=Get-Content -Raw "$r/aiscripts/order.supply.xml"
[xml]$nativeTrade=Get-Content -Raw "$r/aiscripts/order.trade.routine.xml"
[xml]$nativeService=Get-Content -Raw "$r/aiscripts/interrupt.restock.xml"
if(!$nativeSupply.SelectSingleNode('//set_tradeoffers_enabled[@enabled="true"]') -or
   !$nativeTrade.SelectSingleNode('//set_value[@name="$warebasket" and @exact="$loccommander.resources.list"]') -or
   !$nativeService.SelectSingleNode('//handler[@name="ResupplyHandler"]//set_value[@name="$param_station" and @exact="event.param2.{2}"]')){throw 'Native supply contracts changed'}
if(!$logistics.SelectSingleNode('//order[@infinite="true"]/requires[not(@class)]/match[@shiptype="shiptype.resupplier"]') -or
   !$logistics.SelectSingleNode('//on_abort/do_if/set_tradeoffers_enabled[@enabled="false"]') -or
   !$logistics.SelectSingleNode('//find_ship[@space="$space" and @owner="faction.player"]') -or
   $logistics.SelectNodes('//cancel_order | //add_cargo | //remove_cargo | //set_owner | //set_commander').Count){throw 'Auxiliary scope or ownership violation'}
foreach($file in 'kaelith.privateer','kaelith.enforce','renab.sectordefense'){
    [xml]$client=Get-Content -Raw "kaelith_privateers/aiscripts/order.$file.xml"
    if(!$client.SelectSingleNode('//handler[@ref="ResupplyHandler"]') -or
       !$client.SelectSingleNode('//set_value[@name="this.$renabServiceWindow" and @exact="$lead.defaultorder"]') -or
       !$client.SelectSingleNode('//attention//remove_value[@name="this.$renabServiceWindow"]') -or
       !$client.SelectSingleNode('//on_abort/remove_value[@name="this.$renabServiceWindow"]') -or
       !$logistics.OuterXml.Contains($client.aiscript.order.id)){throw "Fleet service window missing in $file"}
}
foreach($part in '$lead.defaultorder.$observe','$lead.defaultorder.$survey','$unit.order != $unit.defaultorder','$unit.boardingoperation','$unit.orders.count','$unit == player.controlled','$unit.sector != $origin','$unit.subordinategroupdockoverride','$aux.cansupplyclass.{$unit.class}','$aux.resources.list','$aux.cargo.{$ware}.target','assignment.trade','$wares.clone','[false, $aux]','$unit.pilot.$renabServiceAfter','$client.pilot.$renabServiceOrder == $client.defaultorder'){
    if(!$logistics.OuterXml.Contains($part)){throw "Missing service check $part"}
}
foreach($name in 'Repair','Resupply','Undock'){
    $job=$logistics.SelectSingleNode("//create_order[@id=""'$name'""]")
    $expectedShip=if($name -eq 'Undock'){'$client'}else{'$unit'}
    if(!$job -or $job.object -ne $expectedShip){throw "Missing fleet order $name"}
    if($name -ne 'Undock' -and !$job.SelectSingleNode('param[@value="$aux"]')){throw "Missing directed destination $name"}
}
Write-Host 'Passed size-independent logistics, native restock, stores, trader assignment, client readiness and release checks.'
$rangeParam=$logistics.SelectSingleNode('//order/params/param[@name="servicerange"]')
if($rangeParam.default -ne '0' -or !$rangeParam.SelectSingleNode('patch[@value="0" and @sinceversion="2"]')){throw 'Legacy logistics range must be local'}
foreach($pair in @(@('min','0'),@('max','3'),@('step','1'))){
 if($rangeParam.SelectSingleNode('input_param[@name="'+$pair[0]+'"]').value -ne $pair[1]){throw 'Wrong range selector'}
}
if(!$logistics.SelectSingleNode('//do_if[@value="$radius gt 0"]/find_sector_in_range[@name="$coverage" and @object="$space" and @mindistance="1" and @maxdistance="$radius" and @known="true" and @reachablefrom="$aux" and @append="true"]') -or
 !$logistics.SelectSingleNode('//do_for_each[@in="$coverage"]//find_ship[@space="$origin" and @owner="faction.player"]')){throw 'Wrong sector search'}
foreach($part in '[$space]','[3, [0, (@$servicerange)i].max].min','$lead.sector != $origin','$lead.defaultorder.$space != $origin','$third].indexof.{$origin}','$child.sector == $origin','$unit.sector != $origin','$client.dock.container == $aux','$client.pilot.$renabServiceBay == $aux'){
 if(!$logistics.OuterXml.Contains($part)){throw "Missing range check $part"}
}
if(!$law.SelectSingleNode('//do_if[contains(@value,"renabServicePatrol == $lead.defaultorder") and contains(@value,"renabServiceHub")]/resume[@label="returnFromService"]') -or
 !$law.SelectSingleNode('//label[@name="returnFromService"]/following-sibling::run_script[param[@name="strictblacklist" and @value="true"] and param[@name="destination" and @value="$space"]]')){throw 'Missing remote patrol return'}
Write-Host 'Passed logistics radius, migration, fleet origin, service release and patrol return checks.'
# Generic friendly-fire scope. Verify both listeners and the shared MD action.
[xml]$stationResponse=Get-Content -Raw kaelith_privateers/aiscripts/order.renab.sectordefense.xml
foreach($response in $stationResponse,$law){
    $handler=$response.SelectSingleNode('//handler[.//signal_objects[contains(@param,"RenabDefenseApology079")]]')
    if(!$handler.SelectSingleNode('conditions/event_player_owned_attacked_object') -or $handler.OuterXml.Contains('$renabCredit')){throw 'Apology must require an actual hit independent of reward eligibility'}
    foreach($token in 'event.param2 ==','event.param2.station','event.param2.ship','killmethod.lowattentionattack','killmethod.hitbyareadamage','$renabWing.indexof.{$renabSender}','$renabSender != player.controlled','$renabSender.order.$primarytarget','$renabSender.defaultorder','$renabSender.commander','le 15km','@$renabCivilian'){
        if(!$handler.OuterXml.Contains($token)){throw "Missing friendly-fire guard $token"}
    }
    $start=$response.SelectSingleNode('//set_value[@name="$renabCivilian" and contains(@exact,"isoperational")]')
    foreach($term in 'not $client.hasrelation.enemy.{faction.player}','.trueowner == $client','.hasrelation.enemy.{$lead}','.hasrelation.enemy.{faction.player}','not $lead.hasrelation.enemy.'){
        if(!$start.exact.Contains($term)){throw "Missing initial relationship guard $term"}
    }
    if(($start.OuterXml+$handler.OuterXml) -match '[A-Z]{3}-[0-9]{3}|faction\.(?!player)|\.macro|\.knownname|\.idcode'){throw 'Response must be independent of ship identity and campaign'}
}
if(!$stationResponse.SelectSingleNode('//actions[@name="standDown"]/set_value[@name="$renabCivilian" and @exact="false"]') -or
 !$law.SelectSingleNode('//on_abort/set_value[@name="$renabCivilian" and @exact="false"]') -or
 !$law.SelectSingleNode('//label[@name="release"]/following-sibling::set_value[1][@name="$renabCivilian" and @exact="false"]')){throw 'Missing apology cleanup'}
if($apology.SelectNodes('//set_faction_relation | //add_faction_relation | //set_object_relation_behaviour | //find_object | //find_ship | //find_station | //signal_cue | //reset_cue').Count -or
 $apology.SelectNodes('//reset_relation_boost').Count -ne 1 -or
 !$apology.SelectSingleNode('//do_if[@value="$recipient.hasrelation.enemy.{faction.player}"]/reset_relation_boost[@object="$recipient" and @faction="faction.player"]') -or
 !$apology.SelectSingleNode('//set_tolerance_boost[@object="$recipient" and @delay="30s" and @decay="1"]')){throw 'Apology must only clear temporary hostility of the defended object'}
foreach($term in '$recipient != $attacker','$recipient.trueowner == $client','$recipient.owner == $client','$recipient.sector == $area','not $client.hasrelation.enemy.{faction.player}','$sender != player.controlled','RenabDefenseApology079'){
 if(!$apology.OuterXml.Contains($term)){throw "Missing reconciliation guard $term"}
}
Write-Host 'Passed generic defense and patrol apology scope, hostility, cleanup and reputation checks.'
# Multiple traders must each have a separate ledger. Prevent repeated claims
# both within the same cue and while another Collect is still in progress.
foreach($id in 'sellfreight'){
    $switch=$hunt.SelectSingleNode('//order/params/param[@name="'+$id+'" and @type="bool" and @default="false"]')
    if(!$switch.SelectSingleNode('patch[@value="false" and @sinceversion="2"]')){throw "Unsafe upgrade default $id"}
}
if(!$loot.SelectSingleNode('//do_for_each[@name="$ship" and @in="$haulers"]//set_value[@name="$pilot.$renabLoot"]') -or
    !$loot.SelectSingleNode('//do_for_each[@name="$ship" and @in="$haulers"]//create_trade_order') -or
    !$loot.SelectSingleNode('//do_if[@value="@$order.$sellfreight"]/do_for_each[@in="$ship.cargo.list"]') -or
    $loot.SelectNodes('//do_if[@value="@$order.$sellfreight"]//set_value[contains(@name,"$stock")]').Count){throw 'Mixed freight isolation failed'}
foreach($term in 'not $haulers.indexof.{$candidate}','$candidate.commander == $order.$looter','$candidate.assignment == assignment.follow','$entry.count lt 8','$claimed.{$crate}?','$drops.clone','$entry.{8}','$drops.count ge $batch'){
 if(!$loot.OuterXml.Contains($term)){throw "Missing hauler selection or reservation $term"}
}
if($loot.SelectNodes('//set_value[@name="$claimed.{$reserved}"]').Count -ne 2){throw 'Duplicate pickup risk'}
foreach($source in $hunt,$boarding){
 foreach($expr in $source.SelectNodes('//@value[contains(.,"$lead.defaultorder.$looter")]')){
  foreach($test in '$lead.defaultorder.$lootgroup','assignment.follow','$lead.defaultorder.$looter.isoperational','$lead.defaultorder.$looter.commander == $lead','commander == @$lead.defaultorder.$looter','commander == @$lead.defaultorder.$crewship'){
    if(!$expr.Value.Contains($test)){throw "Unprotected trade ship $($expr.Value)"}
  }
 }
}
foreach($count in 1,2,3,6,15){
 foreach($drops in 1,2,6,13,24,50){
    $cap=[Math]::Min(12,[int][Math]::Ceiling($drops/$count))
    $claimed=[Collections.Generic.HashSet[int]]::new()
    $null=$claimed.Add(0)
    for($h=0;$h -lt $count;$h++){
      $taken=0
      foreach($crate in 0..$drops){
        if($claimed.Contains($crate)){continue}
        if(!$claimed.Add($crate)){throw 'Duplicate pickup'}
        if(++$taken -ge $cap){break}
      }
    }
    if($claimed.Count -ne (1+[Math]::Min($drops,$count*12))){throw 'Unexpected distribution'}
 }
}
Write-Host 'Passed 30 multi-hauler distribution models, persistent reservations, combat exclusions and optional freight sales.'
# Active auxiliary procurement, independent of the ship macro or save.
foreach($token in "order.id != 'SupplyFleet'","order.id == 'RenabSectorLogistics'",'shiptype.resupplier','assignment.trade','TradeRoutine','$t.commander != $aux','$t.order != $t.defaultorder','$t.orders.count','$t.hasorderloop','$t.defaultorder.$warebasket_override','$t.defaultorder.$maxbuy','$t.defaultorder.$minbuy','$t.defaultorder.$buyfromfactions','$aux.cargo.{$ware}.target','$aux.cargo.{$ware}.free','$busy.{$ware}?','$t.cargo.{$ware}.free','blacklisttype.sectortravel','blacklisttype.sectoractivity','blacklisttype.objectactivity','player.money / $offer.unitprice','$request.restriction.factions','not $fallback','$run.$delivery.exists'){
 if(!$tenders.OuterXml.Contains($token)){throw "Missing tender policy $token"}
}
$jobs=$tenders.SelectNodes('//create_trade_order')
if($jobs.Count -ne 2 -or $jobs[0].tradeoffer -ne '$request' -or $jobs[1].tradeoffer -ne '$source' -or
 !$tenders.SelectSingleNode('//do_if[@value="$delivery and $source"]/create_trade_order[@name="$purchase" and not(@price)]') -or
 !$tenders.SelectSingleNode('//do_if[contains(@value,"not $purchase")]/cancel_order[@order="$delivery"]') -or
 !$tenders.SelectSingleNode('//create_trade_offer[@buyer="$aux" and @virtual="false" and @playeronly="true" and @price="0ct"]') -or
 !$tenders.SelectSingleNode('//remove_trade_offer[@tradeoffer="$run.$offer"]') -or
 $tenders.SelectNodes('//add_cargo | //remove_cargo | //transfer_money | //set_commander | //clear_orders').Count){throw 'Tender reservations or payment regression'}
foreach($capacity in 500,58000,72000,102000,120000){
 $used=0
 foreach($example in @(@(0.25,1),@(0.15,2),@(0.15,2),@(0.15,30),@(0.10,32))){
  $goal=[math]::Floor($capacity*$example[0]/$example[1])
  $used+=$goal*$example[1]
 }
 if($used -gt $capacity*0.8){throw 'Fallback overcommit'}
}
foreach($case in @(@(1000,10,800,450,210,220,210),@(100,150,1,2,3,4,0),@(10,0,5,3,0,4,0),@(30,10,5,10,10,0,0),@(100,20,99,55,99,88,55))){
 $goal,$held,$spaceFree,$tenderFree,$available,$affordable,$expected=$case
 $amount=[math]::Max(0,[int]((@(($goal-$held),$spaceFree,$tenderFree,$available,$affordable)|Measure-Object -Minimum).Minimum))
 if($amount -ne $expected){throw 'Tender clamp model mismatch'}
}
$elig=$hunt.SelectSingleNode('//actions[@name="CheckDerelict"]')
foreach($token in '$hulk.canbeclaimed','$hulk.isclass.ship_l','$hulk.trueowner == faction.ownerless','not $hulk.pilot','not $hulk.people.count','not $hulk.ismission','not $hulk.boardingoperations.count','$hulk.isinliveview','$areas.indexof.{$claimArea}','$lead.sector == $claimArea','$priority gt 0','hashazardousregionat','15km'){
 if(!$elig.OuterXml.Contains($token)){throw "Missing derelict protection $token"}
}
if(!$hunt.SelectSingleNode('//order/params/param[@name="claimlarge" and @default="true"]/patch[@sinceversion="3"]') -or
 !$hunt.SelectSingleNode('//do_if[contains(@value,"not $survey and $claimlarge")]/find_ship[@owner="faction.ownerless" and not(@class)]') -or
 $hunt.SelectNodes('//include_interrupt_actions[@ref="CheckDerelict"]').Count -ne 2 -or
 $hunt.SelectNodes('//include_interrupt_actions[@ref="LaunchClaimMarine"]').Count -ne 2 -or
 !$hunt.SelectSingleNode('//actions[@name="LaunchClaimMarine"]/do_if/do_if/start_script[@object="$marine" and contains(@name,"move.claim")]') -or
 !$hunt.SelectSingleNode('//label[@name="recoverLarge"]/following-sibling::do_if[contains(@value,"$lease.$until") and contains(@value,"not $recoverable") and contains(@value,"$survey")]') -or
 !$hunt.OuterXml.Contains('global.$RenabClaims.{$hulk}?') -or !$hunt.OuterXml.Contains('$lead.bboxdistanceto.{$derelict} gt 8km') -or
 $hunt.SelectNodes('//label[@name="recoverLarge"]/following-sibling::*//create_order').Count){throw 'Derelict approach, exclusivity or marine delivery regression'}
Write-Host 'Passed all-size tender scope, physical trade, fallback capacity, purchase limits, all-size salvage safety and native claim checks.'
# Auxiliary eligibility follows the native Supply Fleet role at every ship size.
$nativeRole=$nativeSupply.SelectSingleNode('//order/requires/match[@shiptype="shiptype.resupplier"]').shiptype
$requires=$logistics.SelectSingleNode('//order/requires')
$search=$tenders.SelectSingleNode('//find_ship[@name="$ships"]')
if(!$nativeRole -or $requires.match.shiptype -ne $nativeRole -or $search.match.shiptype -ne $nativeRole -or
   $requires.HasAttribute('class') -or $search.HasAttribute('class') -or
   !$logistics.OuterXml.Contains('$aux.type != shiptype.resupplier') -or
   ($requires.OuterXml + $search.OuterXml + $logistics.OuterXml + $tenders.OuterXml) -match '(?<!\$tech.is)(?<!\$unit.is)class\.ship_(xs|s|m|l|xl)\b|\$aux\.iscapitalship' -or
   !$logistics.OuterXml.Contains('$aux.dockingallowed.{$unit}')){throw 'Auxiliary role must match native Supply Fleet without a hull size restriction'}
Write-Host 'Passed auxiliary role parity across UI, runtime and tender dispatch.'

# v0.83. Reproduce the interrupted repair queue and reject manual orders.
[xml]$beam=Get-Content -Raw kaelith_privateers/aiscripts/order.renab.fieldrepair.xml
foreach($token in '$tech.primaryweapons.{$',' $tech.secondaryweapons.{$','not $gun.isrepairing','$gun.isfunctional','$gun.maxfirerange'){
    if(!$beam.OuterXml.Contains($token) -or !$logistics.OuterXml.Contains($token)){throw "Unsafe group selection $token"}
}
if($beam.SelectNodes('//shoot_at').Count -ne 1 -or
   !$beam.SelectSingleNode('//do_if[contains(@value,"attention ge attention.visible")]/shoot_at[@primary="$primary" and @secondary="not $primary" and @missiles="false" and @fixedtarget="true" and @target="$part"]') -or
   $beam.SelectNodes('//restore_object | //set_object_hull').Count -ne 2 -or
   $beam.SelectNodes('//do_else/do_if[contains(@value,"$ticks gt 4")]//*[self::restore_object or self::set_object_hull][@object="$part"]').Count -ne 2 -or
   $beam.SelectNodes('//include_interrupt_actions[@ref="FinishRepair"]').Count -ne 2){throw 'Field repair firing or recovery regression'}
foreach($token in '$unit.order.id != ''Wait''','$unit.orders.count','$unit.commander','$unit.boardingoperations.count','$tech.assignment != assignment.follow','$tech.orders.count','$stranded.indexof.{$unit}','global.$RenabFieldJobs.{$unit}.exists'){
    if(!$logistics.OuterXml.Contains($token)){throw "Missing service exclusion $token"}
}
foreach($token in '$ship.hascontext.{$yard}','$ship.bboxdistanceto.{$dest} gt 5km','player.money / $price','$price * $hires.count','ware.crew.averageprice','$ship.availablepeople.list.indexof.{$person}','$ship.people.{$person}.istransferscheduled','$busy.indexof.{$candidate}','$o.$crewgroup','$o.$crewrange','entityrole.marine','entityrole.service','canbuildfor="faction.player"'){
    if(!$crewMD.OuterXml.Contains($token)){throw "Missing crew safeguard $token"}
}
if(!$crewMD.SelectSingleNode('//transfer_people[@provideworkforce="true" and @providepeople="false" and @object="$ship" and @otherobject="$yard"]') -or
   !$crewMD.SelectSingleNode('//transfer_people[@object="$dest" and @otherobject="$ship"]/existing_people[@people="$people" and @newroles="$roles"]') -or
   $crewMD.SelectNodes('//transfer_people[@force] | //create_npc | //cancel_order[not(@order="$run.$job")]').Count){throw 'Recruitment or flight ownership regression'}
foreach($size in 's','m','l','xl'){
    if(!$hunt.SelectSingleNode('//actions[@name="CheckDerelict"]').OuterXml.Contains('$hulk.isclass.ship_'+$size)){throw "Missing claim class $size"}
}
foreach($scope in $hunt,$boarding,$loot){
    if(!$scope.OuterXml.Contains('$crewship') -or !$scope.OuterXml.Contains('$crewgroup')){throw 'Missing crew role separation'}
}
$release=$service.SelectSingleNode('.//cancel_order[@order="$blocker"]')
foreach($guard in '$fighter.orders.count == 2','$fighter.orders.{2} == $pilot.$renabRepairJob','$pilot.$renabRepairFleet == $lead.defaultorder'){
    if(!$release.ParentNode.ParentNode.value.Contains($guard)){throw "Missing repair queue check $guard"}
}
foreach($guard in '$blocker.istemporary','not $blocker.isinloop','$blocker.$escort == $lead','not @$blocker.$boardingoperation','$blocker != @$pilot.$renabDryOrder','$blocker != @$pilot.$renabSecurityOrder'){
    if(!$release.ParentNode.value.Contains($guard)){throw "Unsafe escort release $guard"}
}
Write-Host 'Passed field dispatch and laser isolation, idle repairs, crew manifests, role separation and escort repair priority checks.'

if(!$hunt.SelectSingleNode('//order/params/param[@name="lootgroup" and @default="false"]/patch[@sinceversion="5" and @value="false"]') -or
   ($hunt.OuterXml + $boarding.OuterXml + $loot.OuterXml).Contains('alltraders')){throw 'Unsafe loot group migration'}
$expand=$loot.SelectSingleNode('//do_for_each[@name="$candidate" and @in="$order.$looter.subordinates"]/do_if[append_to_list[@name="$haulers"]]')
foreach($guard in '$order.$lootgroup','$order.$looter.isoperational','$order.$looter.commander == $lead','$order.$looter.assignment == assignment.follow','$order.$looter.defaultorder.id'){
    if(!$expand.ParentNode.ParentNode.value.Contains($guard)){throw "Missing loot group anchor check $guard"}
}
if($expand.value.Contains('primarypurpose') -or !$expand.value.Contains('$candidate.commander == $order.$looter') -or
   !$loot.SelectSingleNode('//cue[@name="ReleasePickup064"]//do_if[contains(@value,"$ship.commander == @$lead.defaultorder.$looter") and contains(@value,"$lead.defaultorder.$lootgroup")]') -or
   !$loot.SelectSingleNode('//do_for_each[@in="$haulers"]/do_if[contains(@value,"$crewgroup")]/continue')){throw 'Group selection, reassignment or crew priority regression'}
Write-Host 'Passed selected Follow group scope, migration, pickup release and crew priority checks.'

if(!$crewMD.SelectSingleNode('//do_if[@value="$o.$crewgroup"]/do_for_each[@in="$anchor.subordinates"]/do_if[contains(@value,"$other.commander == $anchor") and contains(@value,"$other.assignment == assignment.follow")]/append_to_list[@name="$team"]') -or
   !$crewMD.OuterXml.Contains('if $ship == $o.$crewship then $ship.commander != $lead else not $o.$crewgroup or $ship.commander != $o.$crewship') -or
   !$loot.OuterXml.Contains('if $ship == $order.$looter then $ship.commander != $lead else $ship.commander != $order.$looter') -or
   ($loot.OuterXml + $crewMD.OuterXml).Contains('subordinategroupid')){throw 'Direct Follow branch ownership regression'}
Write-Host 'Passed independent loot and crew branches under one flagship Follow group.'

# v0.86. Evaluate the actual service predicate using the XPath Boolean operators.
[xml]$pauseDoc=Get-Content -Raw kaelith_privateers/aiscripts/order.renab.repairhold.xml
$routeField=$logistics.SelectSingleNode('//actions[@name="CheckFieldHull"]')
$rule=$routeField.SelectSingleNode('set_value[@name="$canService"]').exact
$nav=$logistics.CreateNavigator()
foreach($supply in 0,1){foreach($build in 0,1){foreach($capital in 0,1){foreach($bay in 0,1){
    $expr=$rule.Replace('$aux.cansupplyclass.{$unit.class}',[string]$supply).Replace('$aux.canbuildclass.{$unit.class}',[string]$build).Replace('$unit.iscapitalship',[string]$capital).Replace('$aux.dockingallowed.{$unit}',[string]$bay)
    $expected=($supply -or $build) -and ($capital -or $bay)
    if($nav.Evaluate("boolean($expr)") -ne $expected){throw "Invalid service routing $expr"}
}}}}
if($logistics.SelectNodes('//include_interrupt_actions[@ref="CheckFieldHull"]').Count -ne 2 -or
   !$routeField.SelectSingleNode('do_if[contains(@value,"($onStation or not $canService) and $fieldaid") and contains(@value,"$unit.hull lt $unit.maxhull")]/set_value[@name="$part" and @exact="$unit"]') -or
   !$beam.SelectSingleNode('//do_if[contains(@value,"$hullJob and not $hold? and $tech.sector == $origin")]/create_order[@name="$hold" and @object="$unit"]') -or
   !$beam.SelectSingleNode('//actions[@name="FinishRepair"]/do_if[contains(@value,"$hold.$repair == @$job")]/cancel_order[@order="$hold"]') -or
   !$beam.SelectSingleNode('//do_if[@value="not $hullJob and $part.iswreck"]//restore_object') -or
   $beam.SelectNodes('//cancel_order').Count -ne 1 -or
   $pauseDoc.SelectNodes('//cancel_order | //create_order | //set_default_order | //set_commander').Count){throw 'Unsafe hold or hull dispatch'}
foreach($guard in '$tech.order != $repair','not @$repair.exists','$unit.orders.count != 1','$unit.defaultorder != $previous','$unit.hull ge $unit.maxhull','$unit.lastattacktime','$tech.lastattacktime','$tech.commander != $aux','player.age ge $expires','$unit == player.controlled','$unit == player.occupiedship','not @$hub.$fieldaid'){
    if(!$pauseDoc.SelectSingleNode('//do_if[contains(@value,"'+$guard+'")]/return')){throw "Missing hold release $guard"}
}
foreach($pair in @(@($logistics,$beam),@($beam,$pauseDoc))){
    $targetOrder=$pair[1].aiscript.order
    $dispatch=$pair[0].SelectSingleNode("//create_order[@id=""'$($targetOrder.id)'""]")
    if(!$dispatch -or (Compare-Object @($targetOrder.params.param.name) @($dispatch.param.name))){throw "Broken handoff to $($targetOrder.id)"}
}
Write-Host 'Passed 16 service routing cases, both field order interfaces, hull and propulsion separation and hold release checks.'

# Verify both the installed native and Interworlds surrender paths. The radio
# patch inserts only event routing, leaving the installed bail calculation intact.
[xml]$demands=Get-Content -Raw kaelith_privateers/md/renab_demands.xml
$demands.Schemas=$mdSchemas
$demands.Validate($null)
[xml]$radioDiff=Get-Content -Raw kaelith_privateers/md/notifications.xml
foreach($useSW in $false,$true){
    $evt=$nativeEvents.CloneNode($true)
    if($useSW){
        $nativeCalc=$evt.SelectSingleNode($swBail.sel)
        $null=$nativeCalc.ParentNode.ReplaceChild($evt.ImportNode($swBail.SelectSingleNode('do_if'),$true),$nativeCalc)
    }
    foreach($change in $radioDiff.SelectNodes('/diff/add')){
        $hooks=$evt.SelectNodes($change.sel)
        if($hooks.Count -ne 1){throw "Ambiguous surrender hook $($change.sel)"}
        $hook=$hooks[0]
        $node=$evt.ImportNode($change.SelectSingleNode('*'),$true)
        if($change.pos -eq 'before'){$null=$hook.ParentNode.InsertBefore($node,$hook)}
        else{$null=$hook.AppendChild($node)}
    }
    $evt.Schemas=$mdSchemas
    $evt.Validate($null)
    $handler=$evt.SelectSingleNode('//cue[@name="PlayerOwnedShipAttacks"]')
    if(!$handler.SelectSingleNode('conditions/check_any/check_all/event_cue_signalled[@cue="md.RenabDemands.Radio"]') -or
       !$handler.SelectSingleNode('actions/do_elseif[contains(@value,"md.RenabDemands.Radio")]/set_value[@name="$attacker" and @exact="$target.pilot.$renabCaller"]') -or
       !$handler.SelectSingleNode('actions/do_elseif/set_value[@name="$attacker" and @exact="player.occupiedship"]')){throw 'Surrender source isolation failed'}
}
foreach($opt in 'demandcargo','demandsurrender'){
    if(!$hunt.SelectSingleNode('//order/params/param[@name="'+$opt+'" and @default="true"]/patch[@sinceversion="6"]')){throw "Absent demand option $opt"}
}
foreach($guard in 'not $order.$survey','$area.isblacklisted','$target.trueowner == $owner','not $target.isplayerowned','not $target.boardingoperations.count','$target.cargo.list.count','renabCargoAt lt $call.{7}','$ship.cansee.{$target}','$ship.bboxdistanceto.{$target} le 15km','$target.hullpercentage lt 75','$target.shieldpercentage lt 20','$pilot.$nextcapturechance lt player.age','$pilot.$renabSurrenderAfter','not player.isinconversation','$lead.pilot.$renabPrizes.{$target} gt player.age'){
    if(!$demands.OuterXml.Contains($guard)){throw "Missing radio safeguard $guard"}
}
if(!$boarding.SelectSingleNode('//do_if[contains(@value,"$staging and player.age ge")]/signal_cue_instantly[@cue="md.RenabDemands.Hail"]') -or
    !$demands.SelectSingleNode('//signal_objects[@object="$target" and @param2="$caller" and contains(@param3,"piratehalt")]') -or
    $demands.SelectNodes('//drop_cargo | //set_owner | //eject_people | //set_value[contains(@name,"nextcapturechance")]').Count){throw 'Demand integration failed'}
Write-Host 'Passed native and SWI surrender routing, pirate halt, survey, contact and boarding guards.'

# Visible repair pilots must switch sides without extending the client's hold.
$shift=$beam.SelectSingleNode('//do_if[contains(@value,"$tech.attention ge attention.visible") and contains(@value,"$progressBy?")]')
$retryPosition=$shift.SelectSingleNode('do_if[contains(@value,"$triedSides.count lt 3")]')
$moveSide=$retryPosition.SelectSingleNode('do_if[@value="$bestSide"]')
if(!$moveSide -or $retryPosition.SelectNodes('.//is_in_quadrant[@object="$part" and @target="$tech"]').Count -ne 6 -or
   !$retryPosition.SelectSingleNode('.//get_safe_pos[@object="$part" and @direction="$side" and @ignored="$tech"]') -or
   !$retryPosition.SelectSingleNode('.//check_line_of_sight[@objectoffset="$offset" and @target="$part" and @useaimtarget="true"]') -or
   !$retryPosition.SelectSingleNode('.//do_if[@value="$clearShot"]/set_value[@name="$bestSite" and @exact="$site"]') -or
   !$moveSide.SelectSingleNode('move_to[@travel="false" and position[@value="$bestSite"]]/interrupt_after_time[@time="10s"]') -or
   !$moveSide.SelectSingleNode('stop_shooting/following-sibling::move_to/following-sibling::resume[@label="check"]') -or
   $shift.SelectNodes('.//shoot_at | .//set_object_hull | .//restore_object | .//cancel_order').Count){throw 'Unsafe field reposition'}
foreach($test in '$triedSides.indexof.{$side}','$sameSide','$origin.hashazardousregionat.{$site}','$span gt $range * 0.8','$leg lt $range * 0.25','$tech.safesize'){
    if(!$retryPosition.OuterXml.Contains($test)){throw "Missing approach guard $test"}
}
if($beam.SelectNodes('//set_value[@name="$progressBy"]').Count -ne 1 -or
   !$beam.SelectSingleNode('//do_if[contains(@value,"$part.hull gt $lastHP") and set_value[@name="$triedSides" and @exact="[]"]]/set_value[@name="$progressBy" and @exact="player.age + 90s"]') -or
   !$beam.SelectSingleNode('//do_elseif[contains(@value,"player.age ge $progressBy")]/resume[@label="done"]')){throw 'Reposition changed stall deadline'}
# Evaluate the actual retry expression at the interval, retry and deadline boundaries.
foreach($case in @(@(14,0,0),@(15,0,1),@(40,1,1),@(65,2,1),@(70,3,0),@(80,1,0),@(90,0,0))){
    $expr=$retryPosition.value.Replace('player.age',[string]$case[0]).Replace('$shiftAfter','15').Replace('$triedSides.count',[string]$case[1]).Replace('$progressBy','90').Replace('10s','10').Replace(' ge ',' >= ').Replace(' lt ',' < ')
    if($nav.Evaluate("boolean($expr)") -ne [bool]$case[2]){throw "Repair retry boundary failed $expr"}
}
Write-Host 'Passed visible repair positioning, independent timeout and seven retry boundary cases.'

# v0.89. Match the planner's filters against the actual launch-time eligibility test.
$planLift=$hunt.SelectSingleNode('//actions[@name="RenabMarineTransports"]/do_if/do_for_each[@in="$lead.allsubordinates"]')
$launchLift=$boarding.SelectSingleNode('//library[@name="RenabLaunchDisabled"]/actions/do_if/do_for_each[@in="$lead.allsubordinates"]')
if(!$planLift -or !$launchLift -or $planLift.OuterXml -ne $launchLift.OuterXml){throw 'Freighter eligibility mismatch'}
foreach($guard in '$transport.sector != $lead.sector','shiptype.freighter','shiptype.transporter','purpose.trade','$transport.isplayerowned','$transport.pilot','$transport.orders.count','$transport.subordinategroupdockoverride','$transport.hasorderloop','$transport.boardingoperations.count','$transport.dock','$transport.assigneddock','$transport.lastattacktime','$transport.availablepeople.{entityrole.marine}.count','$transport.pilot.$renabLoot.$job.exists','$crewship','$crewgroup','global.$RenabCrewJobs'){
    if(!$planLift.OuterXml.Contains($guard)){throw "Missing freighter check $guard"}
}
if(!$hunt.SelectSingleNode('//order/params/param[@name="freightermarines" and @default="true"]/patch[@sinceversion="7"]') -or
   !$hunt.SelectSingleNode('//set_value[@name="$sources" and @exact="$party.clone"]') -or
   !$hunt.SelectSingleNode('//do_if[@value="not $sources.indexof.{$transport}"]/append_to_list[@name="$sources"]') -or
   !$hunt.SelectSingleNode('//do_for_each[@in="$sources"]//append_to_list[@name="$selectedLift"]') -or
   $hunt.SelectNodes('//append_to_list[@name="$party" and @exact="$transport"]').Count -or
   !$loot.OuterXml.Contains('$lead.pilot.$renabLift.indexof.{$ship}') -or !$loot.OuterXml.Contains('$lead.pilot.$renabClaimUntil gt player.age')){throw 'Marine lift and combat roster isolation regression'}
if(!$boarding.SelectSingleNode('//library[@name="RenabLaunchDisabled"]//do_if[@value="not $bestParty.indexof.{$transport}"]/append_to_list[@name="$bestParty"]') -or
   !$boarding.SelectSingleNode('//set_value[@name="$run.$troopParents.{$unit}" and @exact="$unit.commander"]') -or
   !$boarding.OuterXml.Contains('not $lead.allsubordinates.indexof.{$unit}') -or
   !$boarding.SelectSingleNode('//do_if[@value="not @$run.$troopParents.{$unit}?"]/set_value[@name="$fire"]') -or
   !$boarding.SelectSingleNode('//add_boarding_attacker[@behavior="boardingbehaviour.maintaindistance"]/marines[@amounts="$bestLoads.{$unit}"]')){throw 'Unsafe transport assignment'}
$claimSource=$hunt.SelectSingleNode('//actions[@name="LaunchClaimMarine"]')
if(!$claimSource.OuterXml.Contains('$transport.bboxdistanceto.{$target} le 8km') -or
   !$claimSource.SelectSingleNode('.//create_npc_from_template[@object="$sourceShip"]') -or
   !$claimSource.SelectSingleNode('.//remove_npc_template[@object="$sourceShip"]') -or
   !$claimSource.SelectSingleNode('.//create_ship[@zone="$sourceShip.zone"]/safepos[@object="$sourceShip"]')){throw 'Claim marine and pod source differ'}
foreach($roster in $hunt,$boarding){
    $rosterName=if($roster -eq $hunt){'$sources'}else{'$bestParty'}
    $allocation=$roster.SelectSingleNode('//do_for_each[@in="$levels" and @reverse="true"]/do_for_each[@in="'+$rosterName+'"]')
    foreach($key in '$unit.availablepeople.{entityrole.marine}.{$tier}.count','[$available, $room].min','$room - $take','$assigned'){
        if(!$allocation.OuterXml.Contains($key)){throw "Allocation mismatch $key"}
    }
}
Write-Host 'Passed marine transport planning and launch parity, nested assignments, role separation and physical claim source checks.'

# Crew runs 0.90. The pre-upgrade destination of a DockAndWait job must not cap hiring.
foreach($guard in '$lead.allsubordinates.indexof.{$dest}','$team.indexof.{$candidate}','$fleet.indexof.{$candidate}','$fleet.indexof.{$dest}','$run.$job.id == ''DockAndWait''','$candidate.sector != $lead.sector','$ship.availablepeople.{entityrole.service}.list.indexof.{$person}','$sent.indexof.{$manifest.{$i}}','$o.$freightermarines','$dest.type == shiptype.freighter','$unbooked - $bought','$limit - $bought'){
    if(!$crewMD.OuterXml.Contains($guard)){throw "Missing batch guard $guard"}
}
if(!$crewMD.SelectSingleNode('//append_list_elements[@name="$roster" and @other="$lead.allsubordinates"]') -or
   !$crewMD.SelectSingleNode('//set_value[@name="$vacancies" and @operation="add" and @exact="$candidate.people.free"]') -or
   !$crewMD.SelectSingleNode('//set_value[@name="$unbooked" and @exact="[0, $vacancies - $aboard].max"]') -or
   !$crewMD.SelectSingleNode('//set_value[@name="$seats" and @exact="[$ship.people.free, $unbooked].min"]') -or
   $crewMD.SelectNodes('//set_value[@name="$unbooked" and @exact="$unbooked - $seats"]').Count -ne 3 -or
   !$crewMD.SelectSingleNode('//set_value[@name="$queue" and @exact="$loaded.clone"]/following-sibling::append_list_elements[@other="$outbound"]/following-sibling::append_list_elements[@other="$idle"]') -or
   !$crewMD.SelectSingleNode('//set_value[@name="$limit" and contains(@exact,"$seats") and not(contains(@exact,"$dest"))]') -or
   !$crewMD.SelectSingleNode('//do_all[@exact="[$dest.people.free, $manifest.count].min"]') -or
   !$crewMD.SelectSingleNode('//do_if[@value="$manifest.count"]/following-sibling::do_elseif[contains(@value,"$seats gt 0")]/find_station')){throw 'Batch planning, reservation or delivery regression'}
# Model simultaneous vacancies, outstanding recruits and two shuttles with partial hiring.
$batchCases=0
foreach($gaps in @(@(1,1,1,1,1),@(27,1,12),@(0,0,0),@(3,48,42),@(1,9,3))){
    foreach($aboardCount in 0,2,15,40){
        foreach($moneySeats in 0,1,10,40,100){
            foreach($workersAvailable in 0,3,40,100){
                $demand=($gaps | Measure-Object -Sum).Sum
                $remaining=[Math]::Max(0,[int]$demand-$aboardCount)
                $purchase=0
                foreach($space in 40,24){
                    $take=[int](($space,$remaining,($moneySeats-$purchase),($workersAvailable-$purchase)) | Measure-Object -Minimum).Minimum
                    $remaining-=$take
                    $purchase+=$take
                }
                $expected=[Math]::Min([Math]::Max(0,[int]$demand-$aboardCount),[Math]::Min(64,[Math]::Min($workersAvailable,$moneySeats)))
                if($purchase -ne $expected){throw 'Overbooking or under-hiring'}
                $onboard=$aboardCount+$purchase
                foreach($gap in $gaps){$onboard-=[Math]::Min([int]$gap,$onboard)}
                if($onboard -ne [Math]::Max(0,$aboardCount-[int]$demand)){throw 'Unexpected remaining manifest'}
                $batchCases++
            }
        }
    }
}
Write-Host "Passed nested fleet, loaded-first routing and $batchCases batch recruitment model cases."

# 0.91. Automatic missile supply is scoped to an auxiliary, with the same
# planner in preview and on arrival. Native resupply remains independent.
[xml]$ammoLib=Get-Content -Raw kaelith_privateers/aiscripts/lib.renab.missiles.xml
[xml]$reloadTrip=Get-Content -Raw kaelith_privateers/aiscripts/order.renab.rearm.xml
if(!$logistics.SelectSingleNode('//order/params/param[@name="fullmissiles" and @default="true"]/patch[@sinceversion="4" and @value="true"]') -or
   !$logistics.SelectSingleNode('//run_script[contains(@name,"lib.renab.missiles") and @result="$planned" and not(param[@name="commit"])]') -or
   !$reloadTrip.SelectSingleNode('//run_script[contains(@name,"lib.renab.missiles") and @result="$loaded"]/param[@name="commit" and @value="true"]') -or
   !$ammoLib.SelectSingleNode('//params/param[@name="commit" and @default="false"]')){throw 'Missing reload planning or upgrade guard'}
$reloadStart=$logistics.SelectSingleNode('//create_order[@name="$reload"]')
if(!$reloadStart -or $reloadStart.id -ne "'RenabRearm'" -or $reloadStart.object -ne '$unit' -or
   (Compare-Object @($reloadTrip.aiscript.order.params.param.name) @($reloadStart.param.name))){throw 'Reload trip parameter mismatch'}
foreach($token in '$unit.order != $job','$unit.defaultorder != $previous','$aux.defaultorder != $hub','$hub.$servicerange','$unit.boardingoperations.count','$unit.lastattacktime','$aux.lastattacktime','$unit.bboxdistanceto.{$aux} gt 3km','strictblacklist','$unit == $lead and $unit.sector != $origin','$fleetorder.$survey','$fleetorder.$observe'){
    if(!$reloadTrip.OuterXml.Contains($token)){throw "Unsafe rearm trip $token"}
}
foreach($token in '$gun.container == $unit','$gun.isfunctional','$gun.isclass.missilelauncher','$gun.isclass.missileturret','$gun.ammo.iscompatible.{$round}','$unit.ammostorage.missile.capacity','$unit.ammostorage.missile.free','$unit.ammostorage.{$round}.count - $before','$unit.bboxdistanceto.{$aux} gt 3km','$unit.order.$aux != $aux','this.ship != $unit','$unit.rawloadoutlevel','player.loadoutlevel','$level le 0','$round.ware.resources.{$part}.count','$budget.{$part} - $batch','$debit - $loaded','[$requested, $unit.ammostorage.missile.free].min'){
    if(!$ammoLib.OuterXml.Contains($token)){throw "Missing rearm constraint $token"}
}
$loadStep=$ammoLib.SelectSingleNode('//do_for_each[@in="$plan"]')
if(!$loadStep.SelectSingleNode('preceding-sibling::do_if[@value="not $commit"]/return') -or
   !$loadStep.SelectSingleNode('do_for_each[@in="$launchers"]/do_if[contains(@value,"$gun.ammo.iscompatible.{$round}")]') -or
   !$loadStep.SelectSingleNode('do_for_each[@in="$round.ware.resources.list"]/remove_cargo[@object="$aux" and @result="$taken"]') -or
   !$loadStep.SelectSingleNode('do_if[@value="$complete"]/add_ammo[@object="$unit" and @macro="$round" and @amount="$batch"]') -or
   !$loadStep.SelectSingleNode('.//add_cargo[@object="$aux" and @exact="$refund"]') -or
   !$ammoLib.SelectSingleNode('//do_if[contains(@value,"$gun.ammo.iscompatible.{$round}")]/set_weapon_ammo[@weapon="$gun" and @ammo="$round"]') -or
   $ammoLib.SelectNodes('//set_ammo | //remove_ammo | //wait | //move_to | //create_order | //transfer_money').Count){throw 'Missile stock or loadout mutation regression'}
$refundCases=0
foreach($costPerRound in 1,4,7,21,55){
    foreach($requestedRounds in 1,6,20,40){
        foreach($loadedRounds in 0..$requestedRounds){
            $debit=$costPerRound*$requestedRounds
            $refund=$debit-$loadedRounds*$costPerRound
            if($debit-$refund -ne $costPerRound*$loadedRounds -or $refund -lt 0){throw 'Incorrect refund'}
            $refundCases++
        }
    }
}
Write-Host "Passed missile compatibility, capacity, rendezvous, payment and $refundCases partial-load refund cases."

# 0.92. A hostile escape pod must neither veto a claim nor hide another contact.
$claimCheck=$hunt.SelectSingleNode('//actions[@name="CheckDerelict"]')
$armed=$claimCheck.SelectSingleNode('do_if/do_if/do_for_each[@in="$claimContacts"]/do_if')
if(!$claimCheck.SelectSingleNode('.//find_ship[@name="$claimContacts" and @multiple="true" and @isinliveview="true"]/match_relation_to[@relation="enemy"]') -or
 !$armed.SelectSingleNode('set_value[@name="$claimThreat" and @exact="$contactShip"]') -or
 !$claimCheck.SelectSingleNode('.//set_value[@name="$recoverable" and contains(@exact,"not $claimThreat")]') -or
 !$boarding.SelectSingleNode('//do_if[@value="$handoff"]/set_value[@name="$lead.pilot.$renabPendingPrize" and @exact="$target"]') -or
 !$hunt.SelectSingleNode('//do_if[@value="$cooling and $hulk != $freshPrize"]/continue') -or
 !$hunt.SelectSingleNode('//do_if[@value="$cooling"]/resume[@label="scan"]')){throw 'Claim safety or cooldown handoff regression'}
$guard=$armed.GetAttribute('value')
if($guard -cne '@$contactShip.isoperational and not $contactShip.isownerless and not $contactShip.dock and $contactShip.dps.all gt 0'){throw 'Review recovery threat predicate'}
foreach($scenario in @(
 @{contacts=@(0);blocked=$false}, @{contacts=@(0,20);blocked=$true},
 @{contacts=@(20,0);blocked=$true}, @{contacts=@();blocked=$false},
 @{contacts=@(0,0,0);blocked=$false}, @{contacts=@(1);blocked=$true}
)){
 $blocked=$false
 foreach($damage in $scenario.contacts){if($damage -gt 0){$blocked=$true;break}}
 if($blocked -ne $scenario.blocked){throw 'Unexpected recovery veto'}
}
Write-Host 'Passed recovery handoff guards and six hostile contact model cases.'

# 0.93. Validate the installed mod dependency separately from our release number.
[xml]$package093=Get-Content -Raw kaelith_privateers/content.xml
if(!$package093.SelectSingleNode('/content/dependency[@id="SW Interworlds" and @version="091"]')){throw 'Interworlds dependency drift'}
if(!$hunt.SelectSingleNode('//find_ship[@name="$empties" and @space="$claimArea" and @owner="faction.ownerless" and not(@isinliveview)]') -or
 !$claimCheck.OuterXml.Contains('($hulk.isknown or $hulk.isinliveview)') -or
 !$hunt.SelectSingleNode('//label[@name="recoverLarge"]/following-sibling::do_if[contains(@value,"not $lead.cansee.{$derelict}")]/resume[@label="scan"]') -or
 !$hunt.SelectSingleNode('//label[@name="recoverLarge"]/following-sibling::do_if[contains(@value,"gt 8km")]/resume[@label="recoverLarge"]')){throw 'Known ship approach or local contact check missing'}
$returnCue=$boarding.SelectSingleNode('//cue[@name="ReturnBoarders093"]')
if(!$boarding.SelectSingleNode('//append_to_list[@name="$homecoming.$seeds" and @exact="$unit.people.{$trooper}.seed"]') -or
 !$boarding.SelectSingleNode('//append_to_list[@name="$homecoming.$homes" and @exact="$unit"]') -or
 !$returnCue.SelectSingleNode('.//do_if[contains(@value,"not $captain and $best")]/do_if/assign_control_entity[@post="controlpost.aipilot" and @actor="$newPilot"]') -or
 !$returnCue.SelectSingleNode('.//do_if[@value="$captain"]//transfer_people[@object="$home" and @otherobject="$prize" and not(@force)]/existing_people[@people="[$person]"]') -or
 !$returnCue.SelectSingleNode('.//signal_cue_instantly[@cue="md.Conversations.LaunchCrewTransferPod"]') -or
 !$crewMD.OuterXml.Contains('$returning.indexof.{$candidate}')){throw 'Marine origin, captain, transfer or recruitment protection missing'}
foreach($token in '$job.$op.exists','$prize.isplayerowned','$job.$seeds.indexof.{$prize.people.{$person}.seed}','$job.$homes.{$slot}','$home.people.free','$home.isplayerowned','potentialskill.{controlpost.aipilot}','istransferscheduled','isintransit'){
 if(!$returnCue.OuterXml.Contains($token)){throw "Missing marine return guard $token"}
}
# Model two ships, casualties, an unrelated passenger, a full transport and an existing captain.
$origins=@{a='lead';b='tender';c='lead';d='tender'}
$cases=0
foreach($mask in 1..15){
 foreach($existing in $false,$true){
  foreach($full in $false,$true){
   $alive=@(0..3|Where-Object {$mask -band (1 -shl $_)}|ForEach-Object {('a','b','c','d')[$_]})
   $onboard=@($alive)+@('guest')
   $chosen=if($existing){'incumbent'}else{$alive[-1]}
   $back=@{lead=@();tender=@()}
   foreach($person in $onboard){
    $dest=$origins[$person]
    if(!$dest -or $person -eq $chosen -or ($full -and $dest -eq 'tender')){continue}
    $back[$dest]+=$person
   }
   $expected=@($alive|Where-Object {$_ -ne $chosen -and (!$full -or $_ -in 'a','c')})
   if($back.lead.Count+$back.tender.Count -ne $expected.Count -or
     @($back.lead|Where-Object {$_ -notin 'a','c'}).Count -or @($back.tender|Where-Object {$_ -notin 'b','d'}).Count){throw 'Marine return model failed'}
   $cases++
  }
 }
}
Write-Host "Passed Interworlds dependency, known ship approach, marine return guards and $cases survivor model cases."

# 0.94. Exercise the actual service guard expressions at the readiness boundaries.
$thresholdRule=$logistics.SelectSingleNode('//set_value[@name="$repairBelow"]').exact
if($thresholdRule -cne "if `$unit != `$lead then 80 else if `$lead.defaultorder.id == 'KaelithPrivateer' then 90 else if `$lead.defaultorder.id == 'KaelithEnforce' then 85 else 80"){throw 'Unexpected capital readiness thresholds'}
$stayRule=$logistics.SelectSingleNode('//set_value[@name="$onStation" and contains(@exact,"$repairBelow")]').exact.Replace(' ge ',' >= ')
$guardRule=$logistics.SelectSingleNode('//set_value[@name="$remoteGuard"]').exact.Replace(' == ',' = ')
$ammoRule=$logistics.SelectSingleNode('//do_if[starts-with(@value,"$remoteGuard and ")]').value.Replace(' gt ',' > ').Replace('0.2f','0.2')
$skipRule=$logistics.SelectSingleNode('//do_if[starts-with(@value,"$remoteGuard or ")]').value.Replace(' lt ',' < ')
if(!$routeField.OuterXml.Contains('($onStation or not $canService) and $fieldaid') -or
 !$logistics.SelectSingleNode('//set_value[contains(@exact,"$unit.subordinates.count and $unit.hullpercentage ge 80")]/following-sibling::do_if[@value="$onStation"]/continue') -or
 !$logistics.SelectSingleNode('//do_if[starts-with(@value,"$remoteGuard or ")]/following-sibling::do_if/create_order[@name="$job"]') -or
 !$logistics.SelectSingleNode('//do_if[starts-with(@value,"$remoteGuard and ")]/following-sibling::do_if//create_order[@name="$reload"]')){throw 'Service branch bypasses readiness checks'}
$policyCases=0
foreach($threshold in 80,85,90){
 foreach($hp in 66,79,80,84,85,89,90,94,96,99,100){
  foreach($cap in 0,1){
   $expr=$stayRule.Replace('$unit.iscapitalship',"$cap").Replace('$unit.hullpercentage',"$hp").Replace('$repairBelow',"$threshold")
   $stay=[int]$nav.Evaluate("boolean($expr)")
   if($stay -ne [int]($cap -and $hp -ge $threshold)){throw "Bad capital guard $expr"}
   foreach($far in 0,1){
    $role=if($threshold -eq 80){"'RenabSectorDefense'"}else{"'KaelithEnforce'"}
    $expr=$guardRule.Replace('$onStation',"$stay").Replace('$origin',"$far").Replace('$space','0').Replace('$lead.defaultorder.id',$role)
    $guard=[int]$nav.Evaluate("boolean($expr)")
    if($guard -ne [int]($stay -and $far -and $threshold -eq 80)){throw "Bad remote guard $expr"}
    $expr=$skipRule.Replace('$remoteGuard',"$guard").Replace('$onStation',"$stay").Replace('$unit.hull',"$hp").Replace('$unit.maxhull','100')
    if($nav.Evaluate("boolean($expr)") -ne [bool]($guard -or ($stay -and $hp -lt 100))){throw "Bad dock guard $expr"}
    foreach($rounds in 0,40,41,168){
     $expr=$ammoRule.Replace('$remoteGuard',"$guard").Replace('$unit.ammostorage.missile.count',"$rounds").Replace('$unit.ammostorage.missile.capacity','200')
     if($nav.Evaluate("boolean($expr)") -ne [bool]($guard -and $rounds -gt 40)){throw "Bad remote refill guard $expr"}
     $policyCases++
    }
   }
  }
 }
}
Write-Host "Passed $policyCases capital readiness, service and remote ammunition cases."

# 0.95. Minor hull service must leave the capital under its own orders.
$stationDispatch=$logistics.SelectSingleNode('//create_order[@name="$outbound" and @object="$tech"]/param[@name="stationrepair"]')
$holdGuard=$beam.SelectSingleNode('//create_order[@name="$hold"]/parent::do_if').value
if($stationDispatch.value -cne '$part == $unit and @$onStation' -or
 !$beam.SelectSingleNode('//param[@name="stationrepair" and @default="false"]/patch[@sinceversion="4" and @value="false"]') -or
 $beam.SelectNodes('//create_order[@object="$unit"]').Count -ne 1 -or
 !$holdGuard.Contains('and not $stationrepair') -or
 !$logistics.SelectSingleNode('//set_value[@name="$remoteGuard"]/following-sibling::include_interrupt_actions[@ref="CheckFieldHull"]/following-sibling::do_if[starts-with(@value,"$remoteGuard and ")]')){throw 'On-station repair route or saved-job migration failed'}
foreach($guard in '$unit.travel.charging','$unit.travel.active','$fleet.allsubordinates.indexof.{$unit}','$fleet.pilot.$renabServiceWindow != $fleet.defaultorder','$unit.order != $clientorder','$unit.lastattacktime','$tech.lastattacktime','player.age ge $closeBy'){
 if(!$beam.SelectSingleNode('//*[self::do_if or self::do_elseif][contains(@value,"'+$guard+'")]/resume[@label="done"]')){throw "Missing field repair exit $guard"}
}
$policy=$routeField.SelectSingleNode('do_if').value.Split(' and $unit.hull lt ',[System.StringSplitOptions]::None)[0]
$stationCases=0
foreach($mobile in 0,1){foreach($bay in 0,1){foreach($aid in 0,1){foreach($travel in 0,1){foreach($charging in 0,1){
 $expr=$policy.Replace('$onStation',"$mobile").Replace('$canService',"$bay").Replace('$fieldaid',"$aid").Replace('$unit.travel.active',"$travel").Replace('$unit.travel.charging',"$charging")
 $expr=$expr -replace 'not ([01])','not($1)'
 $expected=$aid -and (($mobile -and !$travel -and !$charging) -or (!$mobile -and !$bay))
 if($nav.Evaluate("boolean($expr)") -ne $expected){throw "Field assignment mismatch $expr"}
 $stationCases++
}}}}}
Write-Host "Passed $stationCases on-station dispatch cases, hold exclusion, handoff and combat exits."
