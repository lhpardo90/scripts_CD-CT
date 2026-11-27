#!/bin/bash 
umask 022
#-----------------------------------------------------------------------------#
# !SCRIPT: pre_processing
#
# !DESCRIPTION:
#     Script to prepare boundary and initials conditions for MONAN model.
#     
#     Performs the following tasks:
# 
#        o Creates topography, land use and static variables
#        o Ungrib GFS data
#        o Interpolates to model the grid
#        o Creates initial and boundary conditions
#        o Creates scripts to run the model and post-processing (CR: to be modified to phase 3 and 4)
#        o Integrates the MONAN model ((CR: to be modified to phase 3)
#        o Post-processing (netcdf for grib2, latlon regrid, crop) (CR: to be modified to phase 4)
#
#-----------------------------------------------------------------------------#

if [ $# -ne 8 ]
then
   echo ""
   echo "Instructions: execute the command below"
   echo ""
   echo "${0} EXP RESOLUTION NUMBER_OF_LEVELS LABELI RUN_ID FCST"
   echo ""
   echo "EXP         :: Initial or lateral boundary condition dataset (GFS, ERA, or IFS)"
   echo "RESOLUTION  :: Number of horizontal grid cells (global) or regional mesh identifier (e.g., 1024002 for the ~24 km mesh)"
   echo "NUMBER_OF_LEVELS :: Number of vertical levels (e.g., 55)"
   echo "LABELI      :: Forecast initialization date and time (YYYYMMDDHH), e.g., 2026080100"
   echo "RUN_ID      :: Output directory name (must start with YYYYMMDDHH)"
   echo "FCST        :: Forecast length in hours (e.g., 24, 36, 48, etc.)"
   echo ""
   echo "Example for a 24-hour forecast:"
   echo "${0} GFS 1024002 55 2026080100 2026080100_CTRL 24"
   echo ""
   exit 1
fi

if [ -z "${SCRIPTS:-}" ] || [ -z "${DIRHOMED:-}" ]; then
    echo "ERROR: Environment not initialized."
    echo "Run this workflow through 0.run_all.bash."
    exit 1
fi

echo ""
echo "---- Pre Processing ----"
echo ""

# Input variables:--------------------------------------
EXP=${1};         #EXP=GFS
RES=${2};         #RES=1024002
N_MODEL_LEV=${3}; #N_MODEL_LEV=55
YYYYMMDDHHi=${4}; #YYYYMMDDHHi=2024012000
RUN_ID=${5};      #RUN_ID=2024012000_CTRL
FCST=${6};        #FCST=24
INIT_MODE=${7}
YYYYMMDDHHi_restart=${8}
#-------------------------------------------------------

case "${INIT_MODE}" in
    COLD)
        PRE_START_TIME="${YYYYMMDDHHi}"
        ;;
    RESTART)
        PRE_START_TIME="${YYYYMMDDHHi_restart}"

        if [[ ! "${PRE_START_TIME}" =~ ^[0-9]{10}$ ]]; then
            echo "ERROR: Invalid restart timestamp." >&2
            exit 1
        fi

        if [[ "${MODERUN}" != "R" ]]; then
            echo "ERROR: Restart PRE requires MODERUN=R." >&2
            exit 1
        fi

        if [[ ! -s "${DATAOUT}/${RUN_ID}/Pre/x1.${RES}.init.nc" ]]; then
            echo "ERROR: Original initialization file missing." >&2
            exit 1
        fi
        ;;
    *)
        echo "ERROR: INIT_MODE must be COLD or RESTART." >&2
        exit 1
        ;;
esac

LBC_FCST="${FCST}"

if [[ "${EXP}" == "IFS" ]]; then
    if [[ ! "${FCST}" =~ ^[0-9]+$ ]]; then
        echo "ERROR: FCST must be a nonnegative integer." >&2
        exit 1
    fi

    if [[ ! "${PRE_START_TIME:8:2}" =~ ^(00|06|12|18)$ ]]; then
        echo "ERROR: IFS initialization/restart must be at 00, 06, 12 or 18 UTC." >&2
        exit 1
    fi

    # Include the next analysis time when FCST is not divisible by six.
    LBC_FCST=$(( ((10#$FCST + 5) / 6) * 6 ))
fi

GFS_DEGRIB_FCST="${FCST}"
GENERATE_LBCS=true

if [[ "${INIT_MODE}" == "RESTART" ]]; then

    if ! [[ "${LBCINT}" =~ ^[1-9][0-9]*$ ]] ||
       (( LBCINT % 3600 != 0 )); then
        echo "ERROR: Invalid LBCINT." >&2
        exit 1
    fi

    LBC_HOURS=$((LBCINT / 3600))

    # Ensure boundary conditions extend beyond the segment end.
    LBC_FCST=$(( ((FCST + LBC_HOURS - 1) / LBC_HOURS) * LBC_HOURS ))

    original_epoch=$(
        date -u -d \
        "${YYYYMMDDHHi:0:4}-${YYYYMMDDHHi:4:2}-${YYYYMMDDHHi:6:2} ${YYYYMMDDHHi:8:2}:00:00" \
        +%s
    ) || exit 1

    restart_epoch=$(
        date -u -d \
        "${PRE_START_TIME:0:4}-${PRE_START_TIME:4:2}-${PRE_START_TIME:6:2} ${PRE_START_TIME:8:2}:00:00" \
        +%s
    ) || exit 1

    if (( restart_epoch < original_epoch ||
          (restart_epoch - original_epoch) % LBCINT != 0 )); then
        echo "ERROR: Restart time is before initialization or not aligned with LBCINT." >&2
        exit 1
    fi

    # GFS uses forecast hours relative to its original cycle.
    elapsed_hours=$(( (restart_epoch - original_epoch) / 3600 ))
    GFS_DEGRIB_FCST=$((elapsed_hours + LBC_FCST))

    # Check whether boundary conditions need to be generated
    GENERATE_LBCS=false

    for ((offset=0; offset<=LBC_FCST*3600; offset+=LBCINT)); do

        lbc_stamp=$(date -u -d "@$((restart_epoch + offset))" \
            +'%Y-%m-%d_%H.%M.%S') || exit 1

        if [[ ! -s "${DATAOUT}/${RUN_ID}/Pre/lbc.${lbc_stamp}.nc" ]]; then
            GENERATE_LBCS=true
            break
        fi

    done

    if [[ "${GENERATE_LBCS}" == "false" ]]; then
        echo "All required LBCs already exist. Skipping generation."
    fi
fi

# Local variables--------------------------------------
# Calculating CIs and final forecast dates in model namelist format:
yyyymmddi=${YYYYMMDDHHi:0:8}
hhi=${YYYYMMDDHHi:8:2}
yyyymmddhhf=$(date +"%Y%m%d%H" -d "${yyyymmddi} ${hhi}:00 ${FCST} hours" )
final_date=${yyyymmddhhf:0:4}-${yyyymmddhhf:4:2}-${yyyymmddhhf:6:2}_${yyyymmddhhf:8:2}.00.00
export DIRRUN="${DIRHOMED}/run.${RUN_ID}"

if [[ -e "${DIRRUN}" ]]; then
    echo "ERROR: Existing working directory: ${DIRRUN}" >&2
    exit 1
fi
#-------------------------------------------------------

echo -e  "${GREEN}==>${NC} Scripts_CD-CT last commit: \n"
git log | head -1


if [ ! -d ${DATAIN}/fixed ]
then
	echo -e  "${GREEN}==>${NC} copying and linking fixed input data ${SYSTEM_KEYC}... \n"
	mkdir -p ${DATAIN}
	rsync -rv --chmod=ugo=rw ${DIRDADOS}/MONAN_datain/datain/fixed ${DATAIN}
	rsync -rv --chmod=ugo=rwx ${DIRDADOS}/MONAN_datain/execs ${DIRHOMED}
	ln -sf ${DIRDADOS}/MONAN_datain/datain/WPS_GEOG ${DATAIN}
fi

# Install the repository-maintained IFS Vtable.
if [[ "${EXP}" == "IFS" ]]; then
    if [[ ! -s "${SCRIPTS}/vtables/Vtable.IFS" ]]; then
        echo "ERROR: Missing ${SCRIPTS}/vtables/Vtable.IFS" >&2
        exit 1
    fi

    cp "${SCRIPTS}/vtables/Vtable.IFS" \
       "${DATAIN}/fixed/Vtable.IFS" || exit 1
fi
#----------------------------------------------------------------------------------

# Building MP_THOMPSON DBL tables
echo ""
echo -e  "${GREEN}==>${NC} Building MP_THOMPSON DBL tables ...\n"

files_needed=("${DATAIN}/fixed/MP_THOMPSON_QRacrQG_DATA.DBL" "${DATAIN}/fixed/MP_THOMPSON_QRacrQS_DATA.DBL" "${DATAIN}/fixed/MP_THOMPSON_freezeH2O_DATA.DBL" "${DATAIN}/fixed/MP_THOMPSON_QIautQS_DATA.DBL")

if [ ! -s ${DATAIN}/fixed/MP_THOMPSON_QRacrQG_DATA.DBL ]  || [ ! -s ${DATAIN}/fixed/MP_THOMPSON_QRacrQS_DATA.DBL ] || [ ! -s ${DATAIN}/fixed/MP_THOMPSON_freezeH2O_DATA.DBL ] || [ ! -s ${DATAIN}/fixed/MP_THOMPSON_QIautQS_DATA.DBL ]; then
   echo -e  "${GREEN}==>${NC} This calculation can take around 2 minutes on a supercomputer...\n"

   rm -f ${EXECS}/MP_THOMPSON_*_DATA.DBL
   rm -f ${DATAIN}/fixed/MP_THOMPSON_*_DATA.DBL

   cd ${EXECS}
   ${EXECS}/build_tables

   mv ${EXECS}/MP_THOMPSON_QRacrQG_DATA.DBL    ${DATAIN}/fixed
   mv ${EXECS}/MP_THOMPSON_QRacrQS_DATA.DBL    ${DATAIN}/fixed
   mv ${EXECS}/MP_THOMPSON_freezeH2O_DATA.DBL  ${DATAIN}/fixed
   mv ${EXECS}/MP_THOMPSON_QIautQS_DATA.DBL    ${DATAIN}/fixed

   chmod 755 ${DATAIN}/fixed/MP_THOMPSON_*_DATA.DBL
   chgrp $USER ${DATAIN}/fixed/MP_THOMPSON_*_DATA.DBL

   # verify here if the tables were created 
   for file in "${files_needed[@]}"
   do
     if [ -s "${file}" ] ; then
       echo ""
       echo -e "${GREEN}==>${NC} File ${file} generated sucessfully in ${EXECS} and moved to ${DATAIN}/fixed!"
       echo
     else
       echo -e  "\n${RED}==>${NC} ***** ATTENTION *****\n"   
       echo -e  "${RED}==>${NC} [${0}] An error occurred during MP_THOMPSON build_tables. At least the file ${file} was not generated. \n"
       exit -1
     fi
   done
else
   echo -e "${GREEN}==>${NC} MP_THOMPSON DBL tables already exist in ${DATAIN}/fixed!"
fi


# Copying NoahmpTable.TBL from source to datain folder
echo ""
echo -e "${GREEN}==>${NC} Copying NoahmpTable.TBL from source code to datain fixed folder ...\n"

if [ ! -s ${DATAIN}/fixed/NoahmpTable.TBL ]
then
   if [ -s ${MONANDIR}/src/core_atmosphere/physics/physics_noahmp/parameters/NoahmpTable.TBL ]; then
      cp -f ${MONANDIR}/src/core_atmosphere/physics/physics_noahmp/parameters/NoahmpTable.TBL ${DATAIN}/fixed
      chmod 755 ${DATAIN}/fixed/NoahmpTable.TBL
   else
      echo -e "${RED}==>${NC} File NoahmpTable.TBL not found in ${MONANDIR}. Please run script 1.install_monan.bash first. \n"
      exit -1
   fi
else
   echo -e "${GREEN}==>${NC} File NoahmpTable.TBL already exist in ${DATAIN}/fixed.\n"
fi

#TODO: EGK - Verify if necessary data for NOAH-MP soil colour pre-processing is present in datain folder
echo -e "${GREEN}==>${NC} Verifying if clm_soilcolour_21class_30s exist in datain WPS_GEOG folder for running NOAH-MP model with MONAN soil colour table activated ...\n"

if [ ! -d ${DATAIN}/WPS_GEOG/clm_soilcolour_21class_30s/ ]
then
   mkdir -p ${DATAIN}/WPS_GEOG
   cd ${DATAIN}/WPS_GEOG
   echo -e "${GREEN}==>${NC} downloading clm_soilcolour_21class_30s/ folder...\n"
# needs to download data from MONAN dataserver or some mirror... 
#   rm -f ${DATAIN}/WPS_GEOG/wget-log*
#   wget https://...
#   ln -sf ${DIRDADOS}/MONAN_datain/datain/WPS_GEOG/clm_soilcolour_21class_30s ${DATAIN}/WPS_GEOG
else
   echo -e "${GREEN}==>${NC} Folder clm_soilcolour_21class_30s already exist in ${DATAIN}/WPS_GEOG.\n"
fi


# moving back to scripts folder
cd ${SCRIPTS}


# Creating the x1.${RES}.static.nc file once, if does not exist yet:---------------
if [[ "${INIT_MODE}" == "COLD" ]]; then

   if [[ ${EXP} == "GFS" || ${EXP} == "ERA" || ${EXP} == "IFS" ]]; then
      if [ ! -s ${DATAIN}/fixed/x1.${RES}.static.nc ]
      then
         echo -e "${GREEN}==>${NC} Creating static.bash for submiting init_atmosphere to create x1.${RES}.static.nc...\n"
         if ! time ./make_static.bash \
            "${EXP}" "${RES}" "${YYYYMMDDHHi}" "${RUN_ID}" "${FCST}"
         then
            echo "ERROR: Static generation failed." >&2
            exit 1
         fi
      else
         echo -e "${GREEN}==>${NC} File x1.${RES}.static.nc already exist in ${DATAIN}/fixed.\n"
      fi
   else
      echo -e  "\n${RED}==>${NC} ***** ATTENTION *****\n"
      echo -e  "${RED}==>${NC} Static phase fails! Please select EXP=GFS, EXP=ERA, or EXP=IFS.\n"
      echo -e  "${RED}==>${NC} Exiting script. \n"
      exit -1
   fi

fi

if [[ "${INIT_MODE}" == "RESTART" &&
      ! -s "${DATAIN}/fixed/x1.${RES}.static.nc" ]]; then
    echo "ERROR: Static file missing for restart preprocessing." >&2
    exit 1
fi
#----------------------------------------------------------------------------------

# Degrib phase:---------------------------------------------------------------------
if [[ "${GENERATE_LBCS}" == "true" ]]; then

   if [[ "${EXP}" == "IFS" ]]; then
      echo "Submitting Degrib for prepared IFS GRIB data..."

      if ! time bash "${SCRIPTS}/make_degrib_IFS.bash" \
          "${EXP}" "${RES}" "${PRE_START_TIME}" "${RUN_ID}" "${LBC_FCST}"
      then
          echo "ERROR: IFS degrib failed." >&2
          exit 1
      fi

   elif [[ ${EXP} == "GFS" ]]
   then
      echo -e  "${GREEN}==>${NC} Submitting Degrib for GFS data...\n"
      if ! time ./make_degrib_GFS.bash \
         "${EXP}" "${RES}" "${YYYYMMDDHHi}" "${RUN_ID}" "${GFS_DEGRIB_FCST}"
      then
         echo "ERROR: GFS degrib failed." >&2
         exit 1
      fi
   elif [[ ${EXP} == "ERA" ]]
   then
      echo -e  "${GREEN}==>${NC} Submitting Degrib for ERA data...\n"
      if ! time ./make_degrib_ERA5.bash \
         "${EXP}" "${RES}" "${PRE_START_TIME}" "${RUN_ID}" "${LBC_FCST}"
      then
         echo "ERROR: ERA5 degrib failed." >&2
         exit 1
      fi
   else
      echo -e  "\n${RED}==>${NC} ***** ATTENTION *****\n"
      echo -e  "${RED}==>${NC} Degrib phase fails! Please select EXP=GFS, EXP=ERA, or EXP=IFS.\n"
      echo -e  "${RED}==>${NC} Exiting script. \n"
      exit -1
   fi
fi # GENERATE_LBCS
#----------------------------------------------------------------------------------

# Init Atmosphere phase:------------------------------------------------------------
if [[ "${INIT_MODE}" == "COLD" ]]; then

   if [[ ${EXP} == "GFS" || ${EXP} == "ERA" || ${EXP} == "IFS" ]]; then
      echo -e  "${GREEN}==>${NC} Submitting Init Atmosphere for real case...\n"
      if ! time ./make_initatmos.bash \
         "${EXP}" "${RES}" "${N_MODEL_LEV}" "${YYYYMMDDHHi}" "${RUN_ID}" "${FCST}"
      then
         echo "ERROR: Init Atmosphere failed." >&2
         exit 1
      fi
   else
      echo -e  "\n${RED}==>${NC} ***** ATTENTION *****\n"
      echo -e  "${RED}==>${NC} Init Atmosphere phase fails! Please select EXP=GFS, EXP=ERA, or EXP=IFS.\n"
      echo -e  "${RED}==>${NC} Exiting script. \n"
      exit -1
   fi
fi
#----------------------------------------------------------------------------------

# LBCs phase:------------------------------------------------------------
if [[ "${GENERATE_LBCS}" == "true" ]]; then
   if [[ $MODERUN == "R" ]]; then
      echo -e  "${GREEN}==>${NC} Regional simulation: submitting Init Atmosphere to generate lateral boundary conditions...\n"
      if ! time ./make_lbcs.bash \
         "${EXP}" "${RES}" "${N_MODEL_LEV}" "${PRE_START_TIME}" "${RUN_ID}" "${LBC_FCST}"
      then
         echo "ERROR: LBC generation failed." >&2
         exit 1
      fi
   elif [[ $MODERUN == "G" ]]; then
      echo -e  "${GREEN}==>${NC} Global simulation: no need for lateral boundary conditions.\n"
   else
      echo -e  "\n${RED}==>${NC} ***** ATTENTION *****\n"
      echo -e  "${RED}==>${NC} LBCs phase fails! Please select MODERUN=R or G.\n"
      echo -e  "${RED}==>${NC} Exiting script. \n"
      exit -1
   fi
fi
#----------------------------------------------------------------------------------

