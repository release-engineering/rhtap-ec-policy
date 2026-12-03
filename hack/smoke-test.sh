#!/bin/bash
set -euo pipefail

POLICY=./hack/policy/smoketest.yaml
#IMAGE=quay.io/konflux-ci/oras:latest
IMAGE=quay.io/konflux-ci/ec-golden-image:latest

# For the logs
cosign tree "$IMAGE"

# Read the build-time image and Git source from either SLSA provenance format.
if ! COMPONENT=$(cosign download attestation "$IMAGE" | jq -ec '
  .payload | @base64d | fromjson |
  (if .predicateType == "https://slsa.dev/provenance/v1" then
    .predicate.buildDefinition.externalParameters.runSpec.params as $params |
    {
      containerImage: ([$params[] | select(.name == "output-image") | .value][0]),
      source: {git: {
        url: ([$params[] | select(.name == "git-url") | .value][0]),
        revision: ([$params[] | select(.name == "revision") | .value][0])
      }}
    }
  elif .predicateType == "https://slsa.dev/provenance/v0.2" then
    .predicate.buildConfig.tasks[0].invocation.environment.annotations as $annotations |
    (.subject[0].name // empty) as $image |
    ($annotations."pipelinesascode.tekton.dev/sha" // empty) as $revision |
    {
      containerImage: ($image + ":" + $revision),
      source: {git: {
        url: $annotations."pipelinesascode.tekton.dev/repo-url",
        revision: $revision
      }}
    }
  else empty end) |
  select(.containerImage != null and .containerImage != "" and
         .source.git.url != null and .source.git.url != "" and
         .source.git.revision != null and .source.git.revision != "")
'); then
  echo "❌ Could not extract image and Git source from the attestation." >&2
  exit 1
fi

IMAGEJSON=$(jq -nc --argjson component "$COMPONENT" '{components: [$component]}')

# And verify it.
#------------------------------------------------------------------------------
# About --skip-image-sig-check: This is a temporary workaround for the problem
# where the golden-container-image has no image signature after it's pushed.
# Interestingly its attestion does have a signature. The flag should be removed
# once https://redhat.atlassian.net/browse/EC-2501 is resolved. See also
# https://redhat-internal.slack.com/archives/C031J4KBFME/p1796141961183239
#------------------------------------------------------------------------------
if ec validate --skip-image-sig-check --quiet image --images "${IMAGEJSON}" --ignore-rekor --policy "${POLICY}"; then
	echo "✅ All good. ${IMAGE} validated successfully"
	exit 0
else
	echo "❌ Something failed."
	exit 1
fi
