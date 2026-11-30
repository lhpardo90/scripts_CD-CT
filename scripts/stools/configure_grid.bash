#!/bin/bash
# Sourced after RES and DATAIN have been defined.
# Shared grid defaults for static generation and model execution.

# Calculating default parameters for different resolutions
# global mesh
if [[ "$RES" == "40962" ]]; then      #120Km
   CONFIG_DT=600.0
   CONFIG_CONV_INTERVAL="00:15:00"
   CONFIG_LEN_DISP=120000
elif [[ "$RES" == "163842" ]]; then   #60Km
   CONFIG_DT=300.0
   CONFIG_CONV_INTERVAL="00:15:00"
   CONFIG_LEN_DISP=60000
elif [[ "$RES" == "655362" ]]; then   #30Km
   CONFIG_DT=150.0
   CONFIG_CONV_INTERVAL="00:15:00"
   CONFIG_LEN_DISP=30000
elif [[ "$RES" == "1024002" ]]; then  #24Km
   CONFIG_DT=150.0
   CONFIG_CONV_INTERVAL="00:15:00"
   CONFIG_LEN_DISP=24000
elif [[ "$RES" == "2621442" ]]; then  #15Km
   CONFIG_DT=90.0
   CONFIG_CONV_INTERVAL="00:15:00"
   CONFIG_LEN_DISP=15000
elif [[ "$RES" == "5898242" ]]; then  #10Km
   CONFIG_DT=60.0
   CONFIG_CONV_INTERVAL="00:15:00"
   CONFIG_LEN_DISP=10000
elif [[ "$RES" == "23592962" ]]; then  #5km
   CONFIG_DT=30.0
   CONFIG_CONV_INTERVAL="00:15:00"
   CONFIG_LEN_DISP=5000
elif [[ "$RES" == "65536002" ]]; then  #3Km
   CONFIG_DT=18.0
   CONFIG_CONV_INTERVAL="00:15:00"
   CONFIG_LEN_DISP=3000
# regional mesh
elif [[ "$RES" == "655362.REG.AMS_CAR" ]]; then #30 km (AMS + Caribe)
   CONFIG_DT=150.0
   CONFIG_CONV_INTERVAL="00:15:00"
   CONFIG_LEN_DISP=30000
elif [[ "$RES" == "5898242.REG.AMS_CAR" ]]; then #10 km (AMS + Caribe)
   CONFIG_DT=60.0
   CONFIG_CONV_INTERVAL="00:15:00"
   CONFIG_LEN_DISP=10000
elif [[ "$RES" == "23592962.REG.AMS_CAR" ]]; then #5 km (AMS + Caribe)
   CONFIG_DT=30.0
   CONFIG_CONV_INTERVAL="00:15:00"
   CONFIG_LEN_DISP=5000
elif [[ "$RES" == "ellipse_5km_nowcasting" ]]; then #5 km (Bacia do La Plata+Sudeste+Nordeste)
   CONFIG_DT=30.0
   CONFIG_CONV_INTERVAL="00:15:00"
   CONFIG_LEN_DISP=5000
elif [[ "$RES" == "ellipse_3km_nowcasting" ]]; then #3 km (Bacia do La Plata+Sudeste+Nordeste)
   CONFIG_DT=18.0
   CONFIG_CONV_INTERVAL="00:15:00"
   CONFIG_LEN_DISP=3000
else
    # Custom grid settings live beside the mesh, outside Git.
    grid_spec="${DATAIN}/fixed/x1.${RES}.grid.bash"

    if [[ ! -r "$grid_spec" ]]; then
        echo "ERROR: Grid '$RES' has no built-in defaults." >&2
        echo "Create its specification file: $grid_spec" >&2
        echo "Required: CONFIG_DT CONFIG_CONV_INTERVAL CONFIG_LEN_DISP" >&2
        exit 1
    fi

    # Require this file to supply the settings, not inherited variables.
    unset CONFIG_DT CONFIG_CONV_INTERVAL CONFIG_LEN_DISP

    echo "Loading custom grid specification: $grid_spec"
    bash -n "$grid_spec" || exit 1
    source "$grid_spec" || exit 1

    for name in CONFIG_DT CONFIG_CONV_INTERVAL CONFIG_LEN_DISP; do
        if [[ -z "${!name:-}" ]]; then
            echo "ERROR: $grid_spec must define $name." >&2
            exit 1
        fi
    done

    if ! awk -v dt="$CONFIG_DT" -v disp="$CONFIG_LEN_DISP" 'BEGIN {
        number="^[0-9]+([.][0-9]+)?$"
        exit !(dt ~ number && dt+0 > 0 && disp ~ number && disp+0 > 0)
    }'; then
        echo "ERROR: CONFIG_DT and CONFIG_LEN_DISP must be positive numbers." >&2
        exit 1
    fi

    if [[ ! "$CONFIG_CONV_INTERVAL" =~ ^[0-9]{2}:[0-5][0-9]:[0-5][0-9]$ ||
          "$CONFIG_CONV_INTERVAL" == "00:00:00" ]]; then
        echo "ERROR: CONFIG_CONV_INTERVAL must be a positive HH:MM:SS interval." >&2
        exit 1
    fi
fi

# Static-data supersampling policy.
# CONFIG_LEN_DISP is used as the grid-resolution indicator, in metres.
CONFIG_30S_SUPERSAMPLE_FACTOR=$(
    awk -v dx="$CONFIG_LEN_DISP" 'BEGIN {
        if (dx !~ /^[0-9]+([.][0-9]+)?$/ || dx+0 <= 0)
            exit 1
        print (dx+0 <= 1000 ? 3 : 1)
    }'
) || {
    echo "ERROR: Invalid CONFIG_LEN_DISP: $CONFIG_LEN_DISP" >&2
    exit 1
}
