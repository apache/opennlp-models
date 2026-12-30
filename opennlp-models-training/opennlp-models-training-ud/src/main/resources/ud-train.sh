#!/bin/bash

# Licensed to the Apache Software Foundation (ASF) under one
# or more contributor license agreements.  See the NOTICE file
# distributed with this work for additional information
# regarding copyright ownership.  The ASF licenses this file
# to you under the Apache License, Version 2.0 (the
# "License"); you may not use this file except in compliance
# with the License.  You may obtain a copy of the License at
#
#   http://www.apache.org/licenses/LICENSE-2.0
#
# Unless required by applicable law or agreed to in writing,
# software distributed under the License is distributed on an
# "AS IS" BASIS, WITHOUT WARRANTIES OR CONDITIONS OF ANY
# KIND, either express or implied.  See the License for the
# specific language governing permissions and limitations
# under the License.

set -e

# This script facilitates training OpenNLP models on Universal Dependencies (UD) data.

#################################################
# Essential ud-train script configuration       #
# - directories and file locations              #
# - versioning                                  #
#################################################
TRAIN_HOME="./"
ENCODING="UTF-8"
# The file to configure the number of compute threads and training iterations
OPENNLP_CONFIG="ud-train.conf"
# The directory a stable OpenNLP release is located in (OpenNLP 3.x needs Java 21; its models do not load in OpenNLP 2.x)
OPENNLP_HOME="./apache-opennlp-3.0.1"
# The maximum heap of each OpenNLP call (-Xmx), e.g. 16G, or empty for the JVM default, a quarter of the physical memory,
# which is too little for some models, e.g. the English EWT lemmatizer. Set it here or in the environment. bin/opennlp
# reads JAVA_HEAP and ignores JAVA_OPTS (https://github.com/apache/opennlp/issues/1772).
export JAVA_HEAP="${JAVA_HEAP-16G}"
# The target version for training opennlp-models
OPENNLP_MODEL_VERSION="1.4"
# The version of OpenNLP tools to use for training
OPENNLP_VERSION_NUMERIC="3.0.1"
# The directory the resulting binary models are written to
OUTPUT_MODELS="./ud-models-3.0.1"
# The directory the ud treebanks are located in
UD_HOME="./ud-treebanks-v2.19"

#################################################
# Parameters for training, evaluation & release #
#################################################
# Defines which models to train. If 'true', training of that model type is conducted
TRAIN_TOKENIZER="true"
TRAIN_POSTAGGER="true"
TRAIN_SENTDETECT="true"
TRAIN_LEMMATIZER="true"
# If 'true', each resulting model is evaluated, 'false' otherwise
EVAL_AFTER_TRAINING="true"
# If 'true, training of experimental languages will be attempted, otherwise only stable languages & treebanks are used
EXPERIMENTAL_LANGUAGES="false"
# The number of languages to train at the same time, 1 to train them one after the other. Each language runs one OpenNLP
# call at a time, which uses its JVM heap and the Threads of the OPENNLP_CONFIG: plan for CONCURRENCY times both.
# With more than 1, a failing language does not stop the others; the script fails at the end and names the languages.
CONCURRENCY="${CONCURRENCY:-1}"
# If 'true', all release preparation steps are conducted, 'false' otherwise
CREATE_RELEASE="false"
# The public key from the OPENNLP KEYS file in short form
GPG_PUBLIC_KEY=""

# Model(s) to train
declare -a MODELS=("English|en|EWT" "Dutch|nl|Alpino" "French|fr|GSD" "German|de|GSD" "Italian|it|VIT" "Bulgarian|bg|BTB" "Czech|cs|PDTC" "Croatian|hr|SET" "Danish|da|DDT" "Estonian|et|EDT" "Finnish|fi|TDT" "Latvian|lv|LVTB" "Norwegian|no|Bokmaal" "Polish|pl|PDB" "Portuguese|pt|GSD" "Romanian|ro|RRT" "Russian|ru|GSD" "Serbian|sr|SET" "Slovenian|sl|SSJ" "Spanish|es|GSD" "Slovak|sk|SNK" "Swedish|sv|Talbanken" "Ukrainian|uk|IU" "Armenian|hy|BSUT" "Basque|eu|BDT" "Catalan|ca|AnCora" "Georgian|ka|GLC" "Greek|el|GDT" "Kazakh|kk|KTB" "Korean|ko|Kaist" "Icelandic|is|IcePaHC" "Turkish|tr|BOUN" "Afrikaans|af|AfriBooms" "Indonesian|id|GSD" "Irish|ga|IDT" "Persian|fa|PerDT" "Arabic|ar|PADT" "Hindi|hi|HDTB" "Urdu|ur|UDTB" "Japanese|ja|GSD")
# The characters that can end a sentence, for languages whose sentences do not end with the default '.', '!' and '?'.
# Without them, the sentence detector never splits: Hindi ends a sentence with '।' (danda), Urdu with '۔' and '؟'.
# Arabic ends a question with '؟'. OpenNLP 3.1.0 knows the Arabic and Japanese characters itself, the OpenNLP version
# used here does not, so they are given explicitly. In Japanese, '。' nearly always ends a sentence, so with '。！？'
# alone the training data has no counterexamples and the training fails ("Not enough training data"). The closing
# quote '」' mostly does not end a sentence and gives them; the treebank also uses '!' and '?'.
sentence_eos_chars() {
  case "$1" in
    hi) echo "।?!." ;;
    ur) echo "۔؟!." ;;
    ar) echo "؟.!?" ;;
    ja) echo "。！？!?」" ;;
    *) echo "" ;;
  esac
}

# Create output directory
mkdir -p ${OUTPUT_MODELS}

case "${CONCURRENCY}" in
  ''|*[!0-9]*|0) echo "CONCURRENCY must be a positive number, not '${CONCURRENCY}'" >&2; exit 1 ;;
esac

# Trains, evaluates and signs the models of one entry of MODELS
train_language() {
  local i="$1"
  echo -e "\n"
  echo $i
  # Not LANG, which is the locale: Java decodes the arguments, e.g. -eosChars, with its charset
  LANG_NAME=`echo $i | cut -d'|' -f1`
  LANGCODE=`echo $i | cut -d'|' -f2`
  SUBSET=`echo $i | cut -d'|' -f3`
  SUBSETLC=`echo ${SUBSET} | tr '[:upper:]' '[:lower:]'`

  # Tokenizer model
  if [ ${TRAIN_TOKENIZER} == "true" ]; then
    echo -e "Training tokenizer model ${SUBSET} ${LANG_NAME}..."
    ${OPENNLP_HOME}/bin/opennlp TokenizerTrainer.conllu -params ${TRAIN_HOME}/${OPENNLP_CONFIG} -model ${OUTPUT_MODELS}/opennlp-${LANGCODE}-ud-${SUBSETLC}-tokens-${OPENNLP_MODEL_VERSION}-${OPENNLP_VERSION_NUMERIC}.bin -lang ${LANGCODE} -data ${UD_HOME}/UD_${LANG_NAME}-${SUBSET}/${LANGCODE}_${SUBSETLC}-ud-train.conllu -encoding ${ENCODING} > ${OUTPUT_MODELS}/opennlp-${LANGCODE}-ud-${SUBSETLC}-tokens-${OPENNLP_MODEL_VERSION}-${OPENNLP_VERSION_NUMERIC}.train

    if [ ${EVAL_AFTER_TRAINING} == "true" ]; then
      echo -e "Evaluating tokenizer model ${SUBSET} ${LANG_NAME}..."
      ${OPENNLP_HOME}/bin/opennlp TokenizerMEEvaluator.conllu -model ${OUTPUT_MODELS}/opennlp-${LANGCODE}-ud-${SUBSETLC}-tokens-${OPENNLP_MODEL_VERSION}-${OPENNLP_VERSION_NUMERIC}.bin -data ${UD_HOME}/UD_${LANG_NAME}-${SUBSET}/${LANGCODE}_${SUBSETLC}-ud-test.conllu -encoding ${ENCODING} > ${OUTPUT_MODELS}/opennlp-${LANGCODE}-ud-${SUBSETLC}-tokens-${OPENNLP_MODEL_VERSION}-${OPENNLP_VERSION_NUMERIC}.eval
    fi
    if [ ${CREATE_RELEASE} == "true" ]; then
      echo -e "Creating hashes and ASC signature for tokenizer model ${SUBSET} ${LANG_NAME}..."
      sha512sum ${OUTPUT_MODELS}/opennlp-${LANGCODE}-ud-${SUBSETLC}-tokens-${OPENNLP_MODEL_VERSION}-${OPENNLP_VERSION_NUMERIC}.bin > ${OUTPUT_MODELS}/opennlp-${LANGCODE}-ud-${SUBSETLC}-tokens-${OPENNLP_MODEL_VERSION}-${OPENNLP_VERSION_NUMERIC}.bin.sha512
      sha256sum ${OUTPUT_MODELS}/opennlp-${LANGCODE}-ud-${SUBSETLC}-tokens-${OPENNLP_MODEL_VERSION}-${OPENNLP_VERSION_NUMERIC}.bin > ${OUTPUT_MODELS}/opennlp-${LANGCODE}-ud-${SUBSETLC}-tokens-${OPENNLP_MODEL_VERSION}-${OPENNLP_VERSION_NUMERIC}.bin.sha256
      gpg --default-key $GPG_PUBLIC_KEY --armor --output ${OUTPUT_MODELS}/opennlp-${LANGCODE}-ud-${SUBSETLC}-tokens-${OPENNLP_MODEL_VERSION}-${OPENNLP_VERSION_NUMERIC}.bin.asc --detach-sign ${OUTPUT_MODELS}/opennlp-${LANGCODE}-ud-${SUBSETLC}-tokens-${OPENNLP_MODEL_VERSION}-${OPENNLP_VERSION_NUMERIC}.bin
    fi
  fi

  # Sentence model
  if [ ${TRAIN_SENTDETECT} == "true" ]; then
    echo -e "Training sentence model ${SUBSET} ${LANG_NAME}..."
    # The characters are stored in the model, so the evaluation uses them as well
    EOS_CHARS=$(sentence_eos_chars ${LANGCODE})
    EOS_ARGS=()
    if [ -n "${EOS_CHARS}" ]; then
      EOS_ARGS=(-eosChars "${EOS_CHARS}")
    fi
    ${OPENNLP_HOME}/bin/opennlp SentenceDetectorTrainer.conllu -params ${TRAIN_HOME}/${OPENNLP_CONFIG} -model ${OUTPUT_MODELS}/opennlp-${LANGCODE}-ud-${SUBSETLC}-sentence-${OPENNLP_MODEL_VERSION}-${OPENNLP_VERSION_NUMERIC}.bin -lang ${LANGCODE} "${EOS_ARGS[@]}" -data ${UD_HOME}/UD_${LANG_NAME}-${SUBSET}/${LANGCODE}_${SUBSETLC}-ud-train.conllu -encoding ${ENCODING} -sentencesPerSample 10 >${OUTPUT_MODELS}/opennlp-${LANGCODE}-ud-${SUBSETLC}-sentence-${OPENNLP_MODEL_VERSION}-${OPENNLP_VERSION_NUMERIC}.train

    if [ ${EVAL_AFTER_TRAINING} == "true" ]; then
      echo -e "Evaluating sentence model ${SUBSET} ${LANG_NAME}..."
      ${OPENNLP_HOME}/bin/opennlp SentenceDetectorEvaluator.conllu -model ${OUTPUT_MODELS}/opennlp-${LANGCODE}-ud-${SUBSETLC}-sentence-${OPENNLP_MODEL_VERSION}-${OPENNLP_VERSION_NUMERIC}.bin -data ${UD_HOME}/UD_${LANG_NAME}-${SUBSET}/${LANGCODE}_${SUBSETLC}-ud-test.conllu -encoding ${ENCODING} -sentencesPerSample 10 > ${OUTPUT_MODELS}/opennlp-${LANGCODE}-ud-${SUBSETLC}-sentence-${OPENNLP_MODEL_VERSION}-${OPENNLP_VERSION_NUMERIC}.eval
    fi

    if [ ${CREATE_RELEASE} == "true" ]; then
      echo -e "Creating hashes and ASC signature for sentence model ${SUBSET} ${LANG_NAME}..."
      sha512sum ${OUTPUT_MODELS}/opennlp-${LANGCODE}-ud-${SUBSETLC}-sentence-${OPENNLP_MODEL_VERSION}-${OPENNLP_VERSION_NUMERIC}.bin > ${OUTPUT_MODELS}/opennlp-${LANGCODE}-ud-${SUBSETLC}-sentence-${OPENNLP_MODEL_VERSION}-${OPENNLP_VERSION_NUMERIC}.bin.sha512
      sha256sum ${OUTPUT_MODELS}/opennlp-${LANGCODE}-ud-${SUBSETLC}-sentence-${OPENNLP_MODEL_VERSION}-${OPENNLP_VERSION_NUMERIC}.bin > ${OUTPUT_MODELS}/opennlp-${LANGCODE}-ud-${SUBSETLC}-sentence-${OPENNLP_MODEL_VERSION}-${OPENNLP_VERSION_NUMERIC}.bin.sha256
      gpg --default-key $GPG_PUBLIC_KEY --armor --output ${OUTPUT_MODELS}/opennlp-${LANGCODE}-ud-${SUBSETLC}-sentence-${OPENNLP_MODEL_VERSION}-${OPENNLP_VERSION_NUMERIC}.bin.asc --detach-sign ${OUTPUT_MODELS}/opennlp-${LANGCODE}-ud-${SUBSETLC}-sentence-${OPENNLP_MODEL_VERSION}-${OPENNLP_VERSION_NUMERIC}.bin
    fi
  fi

  # POS model
  if [ ${TRAIN_POSTAGGER} == "true" ]; then
    echo -e "Training POS model ${SUBSET} ${LANG_NAME}..."
    ${OPENNLP_HOME}/bin/opennlp POSTaggerTrainer.conllu -params ${TRAIN_HOME}/${OPENNLP_CONFIG} -model ${OUTPUT_MODELS}/opennlp-${LANGCODE}-ud-${SUBSETLC}-pos-${OPENNLP_MODEL_VERSION}-${OPENNLP_VERSION_NUMERIC}.bin -data ${UD_HOME}/UD_${LANG_NAME}-${SUBSET}/${LANGCODE}_${SUBSETLC}-ud-train.conllu -encoding ${ENCODING} -lang ${LANGCODE} > ${OUTPUT_MODELS}/opennlp-${LANGCODE}-ud-${SUBSETLC}-pos-${OPENNLP_MODEL_VERSION}-${OPENNLP_VERSION_NUMERIC}.train

    if [ ${EVAL_AFTER_TRAINING} == "true" ]; then
      echo -e "Evaluating POS model ${SUBSET} ${LANG_NAME}..."
      ${OPENNLP_HOME}/bin/opennlp POSTaggerEvaluator.conllu -model ${OUTPUT_MODELS}/opennlp-${LANGCODE}-ud-${SUBSETLC}-pos-${OPENNLP_MODEL_VERSION}-${OPENNLP_VERSION_NUMERIC}.bin -data ${UD_HOME}/UD_${LANG_NAME}-${SUBSET}/${LANGCODE}_${SUBSETLC}-ud-test.conllu -encoding ${ENCODING} > ${OUTPUT_MODELS}/opennlp-${LANGCODE}-ud-${SUBSETLC}-pos-${OPENNLP_MODEL_VERSION}-${OPENNLP_VERSION_NUMERIC}.eval
    fi

    if [ ${CREATE_RELEASE} == "true" ]; then
      echo -e "Creating hashes and ASC signature for POS model ${SUBSET} ${LANG_NAME}..."
      sha512sum ${OUTPUT_MODELS}/opennlp-${LANGCODE}-ud-${SUBSETLC}-pos-${OPENNLP_MODEL_VERSION}-${OPENNLP_VERSION_NUMERIC}.bin > ${OUTPUT_MODELS}/opennlp-${LANGCODE}-ud-${SUBSETLC}-pos-${OPENNLP_MODEL_VERSION}-${OPENNLP_VERSION_NUMERIC}.bin.sha512
      sha256sum ${OUTPUT_MODELS}/opennlp-${LANGCODE}-ud-${SUBSETLC}-pos-${OPENNLP_MODEL_VERSION}-${OPENNLP_VERSION_NUMERIC}.bin > ${OUTPUT_MODELS}/opennlp-${LANGCODE}-ud-${SUBSETLC}-pos-${OPENNLP_MODEL_VERSION}-${OPENNLP_VERSION_NUMERIC}.bin.sha256
      gpg --default-key $GPG_PUBLIC_KEY --armor --output ${OUTPUT_MODELS}/opennlp-${LANGCODE}-ud-${SUBSETLC}-pos-${OPENNLP_MODEL_VERSION}-${OPENNLP_VERSION_NUMERIC}.bin.asc --detach-sign ${OUTPUT_MODELS}/opennlp-${LANGCODE}-ud-${SUBSETLC}-pos-${OPENNLP_MODEL_VERSION}-${OPENNLP_VERSION_NUMERIC}.bin
    fi
  fi

  # Lemmatizer model
  if [ ${TRAIN_LEMMATIZER} == "true" ]; then
    echo -e "Training Lemmatizer model ${SUBSET} ${LANG_NAME}..."
    ${OPENNLP_HOME}/bin/opennlp LemmatizerTrainerME.conllu -params ${TRAIN_HOME}/${OPENNLP_CONFIG} -model ${OUTPUT_MODELS}/opennlp-${LANGCODE}-ud-${SUBSETLC}-lemmas-${OPENNLP_MODEL_VERSION}-${OPENNLP_VERSION_NUMERIC}.bin -data ${UD_HOME}/UD_${LANG_NAME}-${SUBSET}/${LANGCODE}_${SUBSETLC}-ud-train.conllu -encoding ${ENCODING} -lang ${LANGCODE} > ${OUTPUT_MODELS}/opennlp-${LANGCODE}-ud-${SUBSETLC}-lemmas-${OPENNLP_MODEL_VERSION}-${OPENNLP_VERSION_NUMERIC}.train

    if [ ${EVAL_AFTER_TRAINING} == "true" ]; then
      echo -e "Evaluating Lemmatizer model ${SUBSET} ${LANG_NAME}..."
      ${OPENNLP_HOME}/bin/opennlp LemmatizerEvaluator.conllu -model ${OUTPUT_MODELS}/opennlp-${LANGCODE}-ud-${SUBSETLC}-lemmas-${OPENNLP_MODEL_VERSION}-${OPENNLP_VERSION_NUMERIC}.bin -data ${UD_HOME}/UD_${LANG_NAME}-${SUBSET}/${LANGCODE}_${SUBSETLC}-ud-test.conllu -encoding ${ENCODING} > ${OUTPUT_MODELS}/opennlp-${LANGCODE}-ud-${SUBSETLC}-lemmas-${OPENNLP_MODEL_VERSION}-${OPENNLP_VERSION_NUMERIC}.eval
    fi

    if [ ${CREATE_RELEASE} == "true" ]; then
      echo -e "Creating hashes and ASC signature for Lemmatizer model ${SUBSET} ${LANG_NAME}..."
      sha512sum ${OUTPUT_MODELS}/opennlp-${LANGCODE}-ud-${SUBSETLC}-lemmas-${OPENNLP_MODEL_VERSION}-${OPENNLP_VERSION_NUMERIC}.bin > ${OUTPUT_MODELS}/opennlp-${LANGCODE}-ud-${SUBSETLC}-lemmas-${OPENNLP_MODEL_VERSION}-${OPENNLP_VERSION_NUMERIC}.bin.sha512
      sha256sum ${OUTPUT_MODELS}/opennlp-${LANGCODE}-ud-${SUBSETLC}-lemmas-${OPENNLP_MODEL_VERSION}-${OPENNLP_VERSION_NUMERIC}.bin > ${OUTPUT_MODELS}/opennlp-${LANGCODE}-ud-${SUBSETLC}-lemmas-${OPENNLP_MODEL_VERSION}-${OPENNLP_VERSION_NUMERIC}.bin.sha256
      gpg --default-key $GPG_PUBLIC_KEY --armor --output ${OUTPUT_MODELS}/opennlp-${LANGCODE}-ud-${SUBSETLC}-lemmas-${OPENNLP_MODEL_VERSION}-${OPENNLP_VERSION_NUMERIC}.bin.asc --detach-sign ${OUTPUT_MODELS}/opennlp-${LANGCODE}-ud-${SUBSETLC}-lemmas-${OPENNLP_MODEL_VERSION}-${OPENNLP_VERSION_NUMERIC}.bin
    fi
  fi

}

if [ "${CONCURRENCY}" -eq 1 ]; then
  for i in "${MODELS[@]}"
  do
    train_language "$i"
  done
else
  PIDS=()
  for i in "${MODELS[@]}"
  do
    # Wait until fewer than CONCURRENCY languages are running
    while [ "$(jobs -rp | wc -l)" -ge "${CONCURRENCY}" ]; do
      sleep 5
    done
    ( train_language "$i" ) &
    PIDS+=($!)
  done
  FAILED=()
  for n in "${!PIDS[@]}"
  do
    if ! wait "${PIDS[$n]}"; then
      FAILED+=("${MODELS[$n]}")
    fi
  done
  if [ ${#FAILED[@]} -gt 0 ]; then
    echo -e "\nTraining failed for: ${FAILED[*]}" >&2
    exit 1
  fi
fi

# Conducts finalization steps to collect all training (and evaluation) log files into a zip
if [ ${CREATE_RELEASE} == "true" ]; then
    cd ${OUTPUT_MODELS};
    echo -e "\nCreating ZIP with eval and training logs..."
    zip opennlp-training-eval-logs-${OPENNLP_MODEL_VERSION}-${OPENNLP_VERSION_NUMERIC}.zip *train *.eval
    sha512sum opennlp-training-eval-logs-${OPENNLP_MODEL_VERSION}-${OPENNLP_VERSION_NUMERIC}.zip > opennlp-training-eval-logs-${OPENNLP_MODEL_VERSION}-${OPENNLP_VERSION_NUMERIC}.zip.sha512
    sha256sum opennlp-training-eval-logs-${OPENNLP_MODEL_VERSION}-${OPENNLP_VERSION_NUMERIC}.zip > opennlp-training-eval-logs-${OPENNLP_MODEL_VERSION}-${OPENNLP_VERSION_NUMERIC}.zip.sha256
    gpg --default-key $GPG_PUBLIC_KEY --armor --output opennlp-training-eval-logs-${OPENNLP_MODEL_VERSION}-${OPENNLP_VERSION_NUMERIC}.zip.asc --detach-sign opennlp-training-eval-logs-${OPENNLP_MODEL_VERSION}-${OPENNLP_VERSION_NUMERIC}.zip

    echo -e "\nRemove the path from sha512 and sha256 checksum files"
    # Remove the path from sha512 and sha256 checksum files
    sed -i "" "s|${OUTPUT_MODELS}/||" *.sha512
    sed -i "" "s|${OUTPUT_MODELS}/||" *.sha256

fi