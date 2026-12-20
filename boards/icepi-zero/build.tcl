prj_project open md.ldf
switch $::env(MD_TASK) {
    map { prj_run Map -impl impl -forceAll }
    route { prj_run PAR -impl impl -forceAll }
    bit { prj_run Export -impl impl -forceAll -task Bitgen }
    default { error "Expected map, route or bit" }
}
prj_project close
exit
