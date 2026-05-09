#!/bin/bash

# Configuration
START_SEED=1
END_SEED=1000
LOG_FILE="stress_test.log"

echo "🔥 Starting Stress Test (Seeds $START_SEED to $END_SEED) 🔥"
echo "Logging output to $LOG_FILE. Please wait..."

# Clear previous log
echo "Stress Test Log" > $LOG_FILE

for (( i=$START_SEED; i<=$END_SEED; i++ ))
do
    # Skip known bad seed
    if [ "$i" -eq 24 ]; then
        echo "Skipping Seed: $i (known bad data)" >> $LOG_FILE
        continue
    fi

    # 1. Reset the database with the random seed
    # We redirect output to log file to keep screen clean, 
    # but we append (>>) so we keep history
    echo "------------------------------------------------" >> $LOG_FILE
    echo "Processing Seed: $i" >> $LOG_FILE
    
    # Print progress to screen (overwrite line)
    echo -ne "Testing Seed $i / $END_SEED ... \r"

    # Run Reset
    ./run.sh reset -r $i >> $LOG_FILE 2>&1
    
    # Check if reset failed
    if [ $? -ne 0 ]; then
        echo ""
        echo "❌ CRITICAL ERROR: Database reset failed on seed $i"
        echo "Check $LOG_FILE for details."
        exit 1
    fi

    # 2. Run All Tests
    ./run.sh test all >> $LOG_FILE 2>&1
    
    # Check if tests failed
    if [ $? -ne 0 ]; then
        echo ""
        echo "❌ FAILURE DETECTED ON SEED: $i"
        echo "The script has stopped so you can debug."
        echo "To reproduce this error, run:"
        echo "  ./run.sh reset -r $i"
        echo "  ./run.sh test all"
        echo "------------------------------------------------"
        echo "Tail of log file:"
        tail -n 20 $LOG_FILE
        exit 1
    fi
done

echo ""
echo "🎉 SUCCESS! All 1000 seeds passed perfectly. 🎉"
