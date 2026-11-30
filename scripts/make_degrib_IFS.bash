#!/bin/bash
umask 022

if [ $# -ne 5 ]
then
   echo ""
   echo "Instructions: execute the command below"
   echo ""
   echo "${0} EXP RESOLUTION LABELI RUN_ID FCST"
   echo ""
   echo "EXP         :: Initial or lateral boundary condition dataset (GFS or ERA)"
   echo "RESOLUTION  :: Number of horizontal grid cells (global) or regional mesh identifier (e.g., 1024002 for the ~24 km mesh)"
   echo "LABELI      :: Forecast initialization date and time (YYYYMMDDHH), e.g., 2026080100"
   echo "RUN_ID      :: Output directory name (must start with YYYYMMDDHH)"
   echo "FCST        :: Forecast length in hours (e.g., 24, 36, 48, etc.)"
   echo ""
   echo "Example for a 24-hour forecast:"
   echo "${0} GFS 1024002 2026080100 2026080100_CTRL 24"
   echo ""
   exit 1
fi

# Set environment variables exports:
echo ""
echo -e "\033[1;32m==>\033[0m Moduling environment for MONAN model...\n"
. setenv.bash

echo ""
echo "---- Make Degrib ${EXP} ----"
echo ""

# Standart directories variables:---------------------------------------
DIRHOMES=${DIR_SCRIPTS}/${DIR_SUITE};  mkdir -p ${DIRHOMES}
DIRHOMED=${DIR_DADOS}/${DIR_SUITE};    mkdir -p ${DIRHOMED}
SCRIPTS=${DIRHOMES}/scripts;            mkdir -p ${SCRIPTS}
DATAIN=${DIRHOMED}/datain;              mkdir -p ${DATAIN}
DATAOUT=${DIRHOMED}/dataout;            mkdir -p ${DATAOUT}
SOURCES=${DIRHOMES}/sources;            mkdir -p ${SOURCES}
EXECS=${DIRHOMED}/execs;                mkdir -p ${EXECS}
#----------------------------------------------------------------------

# Input variables:--------------------------------------
EXP=${1};         #EXP=IFS
RES=${2};         #RES=1024002
YYYYMMDDHHi=${3}; #YYYYMMDDHHi=2024012000
RUN_ID=${4};      #RUN_ID=2024012000_CTRL
FCST=${5};        #FCST=24
[[ "$EXP" == IFS && "$MODERUN" == R ]] || { echo 'IFS degrib requires EXP=IFS and MODERUN=R' >&2; exit 1; }
export LBCINT=21600
[[ "$FCST" =~ ^[0-9]+$ && "${YYYYMMDDHHi:8:2}" =~ ^(00|06|12|18)$ ]] || exit 1
FCST=$(( ((10#$FCST + 5) / 6) * 6 ))
# Refuse stale intermediates; do not silently keep output from an older conversion.
for ((offset=0; offset<=FCST; offset+=6)); do
    stamp=$(date -u -d "${YYYYMMDDHHi:0:4}-${YYYYMMDDHHi:4:2}-${YYYYMMDDHHi:6:2} ${YYYYMMDDHHi:8:2}:00 UTC $offset hours" +%Y-%m-%d_%H) || exit 1
    if [[ -e "${DATAOUT}/${RUN_ID}/Pre/IFS:$stamp" ]]; then
        echo "Existing IFS intermediate: ${DATAOUT}/${RUN_ID}/Pre/IFS:$stamp; use a new RUN_ID or archive it first." >&2
        exit 1
    fi
done

#-------------------------------------------------------

DEGRIB_LOG_DIR="${DATAOUT}/${RUN_ID}/Pre/logs/degrib_${EXP}_${YYYYMMDDHHi}_${FCST}h"

# Local variables--------------------------------------
start_date=${YYYYMMDDHHi:0:4}-${YYYYMMDDHHi:4:2}-${YYYYMMDDHHi:6:2}_${YYYYMMDDHHi:8:2}:00:00
yyyymmddi=${YYYYMMDDHHi:0:8}
hhi=${YYYYMMDDHHi:8:2}
yyyymmddhhf=$(date +"%Y%m%d%H" -d "${yyyymmddi} ${hhi}:00 ${FCST} hours" )
final_date=${yyyymmddhhf:0:4}-${yyyymmddhhf:4:2}-${yyyymmddhhf:6:2}_${yyyymmddhhf:8:2}:00:00
export DIRRUN="${DIRHOMED}/run.${RUN_ID}"

if [[ -e "${DIRRUN}" ]]; then
    echo "ERROR: Existing working directory: ${DIRRUN}" >&2
    exit 1
fi

mkdir -p "${DIRRUN}" || exit 1
#-------------------------------------------------------
mkdir -p ${DATAIN}/${RUN_ID}
mkdir -p ${DEGRIB_LOG_DIR}

if [ "$HOSTNAME" = "egeon" ]; then
    mkdir -p ${HOME}/local/lib64
    cp -f /usr/lib64/libjasper.so* ${HOME}/local/lib64
    cp -f /usr/lib64/libjpeg.so* ${HOME}/local/lib64
fi

BNDDIR="${DATAIN}/IFS"

files_needed=("${DATAIN}/fixed/x1.${RES}.static.nc" "${DATAIN}/fixed/Vtable.${EXP}" "${EXECS}/ungrib.exe" "${BNDDIR}/ifs.ml.${YYYYMMDDHHi}.grib" "${BNDDIR}/ifs.sl.${YYYYMMDDHHi}.grib")
for file in "${files_needed[@]}"
do
  if [ ! -s "${file}" ]
  then
    echo -e  "\n${RED}==>${NC} ***** ATTENTION *****\n"
    echo -e  "${RED}==>${NC} [${0}] At least the file ${file} was not generated. \n"
    exit -1
  fi
done

# Copia arquivos necessarios para diretorio DIRRUN
cp -f ${DATAIN}/fixed/x1.${RES}.static.nc ${DIRRUN}
cp -f ${DATAIN}/fixed/Vtable.${EXP} ${DIRRUN}/Vtable
cp -f ${EXECS}/ungrib.exe ${DIRRUN}
cp -f ${SCRIPTS}/namelists/namelist.wps.TEMPLATE ${DIRRUN}/namelist.wps.TEMPLATE
cp -f ${SCRIPTS}/setenv.bash ${DIRRUN}
cp -f ${SCRIPTS}/link_grib.csh ${DIRRUN}
rm -f ${DIRRUN}/degrib_${EXP}.bash

if [[ $MODERUN == "R" ]]; then
   echo "MODERUN=R. Degribbing IFS data for both initial and lateral boundary conditions..."
   dt=$((LBCINT / 3600))
   for ((hour=0; hour<=FCST; hour+=dt)); do
      valid_date=$(date -u -d "${YYYYMMDDHHi:0:4}-${YYYYMMDDHHi:4:2}-${YYYYMMDDHHi:6:2} ${YYYYMMDDHHi:8:2}:00:00 UTC ${hour} hour" +"%Y%m%d%H")
      echo "Temporarily copying IFS data: ifs.ml|sl.${valid_date}.grib"
      if [ ! -s "${BNDDIR}/ifs.ml.${valid_date}.grib" ] || [ ! -s "${BNDDIR}/ifs.sl.${valid_date}.grib" ]
      then
         echo -e "${RED}==>${NC} IFS data not found for ${valid_date}."
         exit 1
      fi
      cp -f "${BNDDIR}/ifs.ml.${valid_date}.grib" "${DATAIN}/${RUN_ID}/"
      cp -f "${BNDDIR}/ifs.sl.${valid_date}.grib" "${DATAIN}/${RUN_ID}/"
   done

   if [ ${SCHEDULER_SYSTEM} != "GENERIC" ]
   then
      sed -e "s,#JOBNAME#,${DEGRIB_jobname},g;
      s,#NNODES#,${DEGRIB_nnodes},g;
      s,#NCPUS#,${DEGRIB_ncpus},g;
      s,#NTASKS#,${DEGRIB_ncores},g;
      s,#NTASKSPNODE#,${DEGRIB_ncpn},g;
      s,#NTHREADS#,${DEGRIB_nthreads},g;
      s,#PARTITION#,${DEGRIB_QUEUE},g;
      s,#WALLTIME#,${DEGRIB_walltime},g;
      s,#OUTPUTJOB#,${DEGRIB_LOG_DIR}/degrib_${EXP}.o,g;
      s,#ERRORJOB#,${DEGRIB_LOG_DIR}/degrib_${EXP}.e,g" \
      ${SCRIPTS}/stools/submit_${SYSTEM_KEY}.bash_TEMPLATE > ${DIRRUN}/degrib_${EXP}.bash
   else
      echo "#!/bin/bash " > ${DIRRUN}/degrib_${EXP}.bash
   fi

   cat << EOF0 >> ${DIRRUN}/degrib_${EXP}.bash

ulimit -s unlimited
ulimit -c unlimited
ulimit -v unlimited

export PMIX_MCA_gds=hash

export LD_LIBRARY_PATH=\$LD_LIBRARY_PATH:${HOME}/local/lib64

cd ${DIRRUN}
. ${SCRIPTS}/setenv.bash

if [ ${SCHEDULER_SYSTEM} == "SLURM" ]; then
   echo "-- SLURM_JOB_ID: \$SLURM_JOB_ID"
elif [ ${SCHEDULER_SYSTEM} == "PBS" ]; then
   echo "-- PBS_JOBID: \$PBS_JOBID"
fi

ldd ungrib.exe

# Decode each GRIB edition in its own directory.
for group in ml sl; do
    pass_dir="${DIRRUN}/ungrib_\${group}"
    prefix="IFS_\${group}"

    mkdir "\$pass_dir" || exit 21

    cp "${DIRRUN}/ungrib.exe" "\$pass_dir/" || exit 21
    cp "${DIRRUN}/link_grib.csh" "\$pass_dir/" || exit 21
    cp "${DIRRUN}/Vtable" "\$pass_dir/" || exit 21

    sed \
        -e "s,#LABELI#,${start_date},g" \
        -e "s,#LABELF#,${final_date},g" \
        -e "s,#LBCINT#,${LBCINT},g" \
        -e "s,#PREFIX#,\$prefix,g" \
        "${DIRRUN}/namelist.wps.TEMPLATE" \
        > "\$pass_dir/namelist.wps" || exit 21

    cd "\$pass_dir" || exit 21
    chmod u+x ungrib.exe link_grib.csh

    ./link_grib.csh "${DATAIN}/${RUN_ID}"/ifs.\${group}.*.grib \
        || exit 21

    echo "Running ungrib for IFS \$group fields"
    status=0
    time mpirun -np 1 ./ungrib.exe || status=\$?

    # Save separate logs for both passes, including failed passes.
    cp namelist.wps \
        "${DEGRIB_LOG_DIR}/namelist.\${group}.${start_date}.wps" \
        || exit 21

    if [[ -f ungrib.log ]]; then
        cp ungrib.log \
            "${DEGRIB_LOG_DIR}/ungrib.\${group}.${start_date}.log" \
            || exit 21
    fi

    if (( status != 0 )) ||
       ! grep -q "Successful completion of program ungrib.exe" ungrib.log
    then
        echo "ERROR: IFS \$group ungrib failed."
        if [[ -f ungrib.log ]]; then
            tail -n 30 ungrib.log
        fi
        exit 21
    fi
done

cd "${DIRRUN}" || exit 21

# Combine model-level and surface WPS records at every required time.
start_epoch=\$(date -u -d "${yyyymmddi} ${hhi}:00:00" +%s) || exit 21

for ((hour=0; hour<=${FCST}; hour+=6)); do
    stamp=\$(date -u -d "@\$((start_epoch + hour*3600))" \
        +%Y-%m-%d_%H) || exit 21

    ml="${DIRRUN}/ungrib_ml/IFS_ml:\$stamp"
    sl="${DIRRUN}/ungrib_sl/IFS_sl:\$stamp"
    combined="${DIRRUN}/IFS:\$stamp"

    if [[ ! -s "\$ml" || ! -s "\$sl" ]]; then
        echo "ERROR: Missing intermediate file for \$stamp"
        echo "  Model levels: \$ml"
        echo "  Surface:      \$sl"
        exit 21
    fi

    cat "\$ml" "\$sl" > "\${combined}.tmp" || exit 21
    mv "\${combined}.tmp" "\$combined" || exit 21

    echo "Created \$combined"
done

   for file in ${DIRRUN}/${EXP}:*; do

       [ -f "\$file" ] || continue

       destination="${DATAOUT}/${RUN_ID}/Pre/\${file##*/}"

       if [ -e "\$destination" ]; then
           rm -f "\$file" || exit 1
       else
           mv "\$file" "\$destination" || exit 1
       fi

   done

   rm -fr ${DATAIN}/${RUN_ID}

echo "End of degrib Job"


EOF0

elif [[ ${MODERUN} == "G" ]]; then
   echo "MODERUN=G. Degribbing IFS data only for initial conditions..."
   cp -f ${BNDDIR}/ifs.ml.${YYYYMMDDHHi}.grib ${DATAIN}/${RUN_ID}
   cp -f ${BNDDIR}/ifs.sl.${YYYYMMDDHHi}.grib ${DATAIN}/${RUN_ID}

   if [ ${SCHEDULER_SYSTEM} != "GENERIC" ]
   then
      sed -e "s,#JOBNAME#,${DEGRIB_jobname},g;
      s,#NNODES#,${DEGRIB_nnodes},g;
      s,#NCPUS#,${DEGRIB_ncpus},g;
      s,#NTASKS#,${DEGRIB_ncores},g;
      s,#NTASKSPNODE#,${DEGRIB_ncpn},g;
      s,#NTHREADS#,${DEGRIB_nthreads},g;
      s,#PARTITION#,${DEGRIB_QUEUE},g;
      s,#WALLTIME#,${DEGRIB_walltime},g;
      s,#OUTPUTJOB#,${DEGRIB_LOG_DIR}/degrib_${EXP}.o,g;
      s,#ERRORJOB#,${DEGRIB_LOG_DIR}/degrib_${EXP}.e,g" \
      ${SCRIPTS}/stools/submit_${SYSTEM_KEY}.bash_TEMPLATE > ${DIRRUN}/degrib_${EXP}.bash
   else
      echo "#!/bin/bash " > ${DIRRUN}/degrib_${EXP}.bash
   fi

   cat << EOF0 >> ${DIRRUN}/degrib_${EXP}.bash

ulimit -s unlimited
ulimit -c unlimited
ulimit -v unlimited

export PMIX_MCA_gds=hash

export LD_LIBRARY_PATH=\$LD_LIBRARY_PATH:${HOME}/local/lib64

cd ${DIRRUN}
. setenv.bash

if [ ${SCHEDULER_SYSTEM} == "SLURM" ]; then
   echo "-- SLURM_JOB_ID: \$SLURM_JOB_ID"
elif [ ${SCHEDULER_SYSTEM} == "PBS" ]; then
   echo "-- PBS_JOBID: \$PBS_JOBID"
fi

ldd ungrib.exe

rm -f GRIBFILE.* namelist.wps

sed -e "s,#LABELI#,${start_date},g;s,#LABELF#,${start_date},g;s,#LBCINT#,${LBCINT},g;s,#PREFIX#,${EXP},g" \
	${DIRRUN}/namelist.wps.TEMPLATE > ${DIRRUN}/namelist.wps

./link_grib.csh ${DATAIN}/${RUN_ID}/ifs.*.${YYYYMMDDHHi}.grib

chmod 755 *
echo ""
date
echo "submetendo jobs ungrib"

time mpirun -np 1 ./ungrib.exe || exit 21

date

grep "Successful completion of program ungrib.exe" ${DIRRUN}/ungrib.log >& /dev/null

if [ \$? -ne 0 ]; then
   echo "  BUMMER: Ungrib generation failed for some yet unknown reason."
   echo " "
   tail -10 ${DIRRUN}/ungrib.log
   echo " "
   exit 21
fi

#
# clean up and remove links
#
   mv ungrib.log ${DEGRIB_LOG_DIR}/ungrib.${start_date}.log
   mv namelist.wps ${DEGRIB_LOG_DIR}/namelist.${start_date}.wps
   mv ${EXP}\:${start_date:0:13} ${DATAOUT}/${RUN_ID}/Pre
   rm -fr ${DATAIN}/${RUN_ID}

echo "End of degrib Job"

EOF0

else
   echo -e  "\n${RED}==>${NC} ***** ATTENTION *****\n"
   echo -e  "${RED}==>${NC} Make degrib phase fails during degrib! Please select REGIONAL=Y or REGIONAL=N so that degrib can be done appropriately.\n"
   echo -e  "${RED}==>${NC} Exiting script. \n"
   exit -1
fi

chmod a+x ${DIRRUN}/degrib_${EXP}.bash

case "${SCHEDULER_SYSTEM}" in
   SLURM)
      echo -e  "${GREEN}==>${NC} Sbatch degrib_${EXP}.bash...\n"
      cd ${DIRRUN}
      sbatch --wait "${DIRRUN}/degrib_${EXP}.bash" || exit 1
        ;;
   PBS)
      echo -e  "${GREEN}==>${NC} Qsub degrib_${EXP}.bash...\n"
      cd ${DIRRUN}
      qsub -W block=true "${DIRRUN}/degrib_${EXP}.bash" || exit 1
       ;;
#    GENERIC)
#      echo "Nenhum gerenciador detectado"
#      ${DIRRUN}/degrib_${EXP}.bash
#      ;;
esac
mv ${DIRRUN}/degrib_${EXP}.bash ${DEGRIB_LOG_DIR}

if [ ${SCHEDULER_SYSTEM} = "SLURM" ]; then
   : # Slurm já gera JOBID na submissão.
elif [ ${SCHEDULER_SYSTEM} = "PBS" ]; then
   JOBID=$(sed -n '4p' ${DEGRIB_LOG_DIR}/degrib_${EXP}.o | awk '{print $3}' | sed "s/.pbs-ha//g")
   mv ${DEGRIB_LOG_DIR}/degrib_${EXP}.o ${DEGRIB_LOG_DIR}/degrib_${EXP}.o.${JOBID}
   mv ${DEGRIB_LOG_DIR}/degrib_${EXP}.e ${DEGRIB_LOG_DIR}/degrib_${EXP}.e.${JOBID}
fi
chmod a+r ${DEGRIB_LOG_DIR}/degrib_${EXP}.o.*
chmod a+r ${DEGRIB_LOG_DIR}/degrib_${EXP}.e.*

files_ungrib=()
for ((offset=0; offset<=FCST; offset+=6)); do
    stamp=$(date -u -d "${YYYYMMDDHHi:0:4}-${YYYYMMDDHHi:4:2}-${YYYYMMDDHHi:6:2} ${YYYYMMDDHHi:8:2}:00 UTC $offset hours" +%Y-%m-%d_%H) || exit 1
    files_ungrib+=("IFS:$stamp")
done

for file in "${files_ungrib[@]}"
do
  if [ ! -s ${DATAOUT}/${RUN_ID}/Pre/${file} ]
  then
    echo -e  "\n${RED}==>${NC} ***** ATTENTION *****\n"
    echo -e  "${RED}==>${NC} Degrib fails! At least the file ${file} was not generated at ${DATAIN}/${RUN_ID}. \n"
    echo -e  "${RED}==>${NC} Check logs at ${DATAOUT}/logs/degrib.* .\n"
    echo -e  "${RED}==>${NC} Exiting script. \n"
    exit -1
  fi
done

chmod 755 ${DATAOUT}/${RUN_ID}/Pre/*
rm -fr ${DIRRUN}
