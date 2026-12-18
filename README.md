# 자연어 명령 6Dof Manipulator

제작한 6축 로봇 암으로 작업대 위의 블록을 집어 옮기는 프로젝트다. “제일 오른쪽 블록을 바구니에 넣어줘”라고 말하면, 로봇은 고정 RGB 카메라로 작업대를 촬영하고 그 장면에서 대상 블록과 바구니를 찾아 작업을 수행한다. 블록을 색상으로 지정하거나, 다른 블록을 기준으로 위치를 설명하거나, 블록 위에 쌓도록 지시할 수 있다.

팀에서 로봇 암을 제작하고, 음성 인식·명령 파싱, 영상 인식·공간 관계 추론, 실기 제어를 연결했다. 언어 모듈에서는 Qwen을 파인튜닝했고, 비전 모듈에서는 작업대 영상으로 객체 슬롯 모델과 색상 분류기, 관계 모델을 학습했다. 실기 데모에서는 인식한 물체의 좌표와 방향을 역기구학과 궤적 제어에 연결했다. 

```mermaid
flowchart LR
    A["한국어 음성"] --> B["Whisper 전사"]
    B --> C["Qwen 명령 파싱"]
    T["한국어 텍스트"] --> C
    D["작업대 RGB 영상"] --> E["객체 슬롯 · 색상 · 자세"]
    C --> F["공간 관계 해석 · 대상 선택"]
    E --> F
    F --> G["PickPlaceCommand"]
    G --> H["작업 FSM · IK · 궤적"]
    H --> I["관절 제어 · CAN"]
```

## 포스터

Qwen의 LoRA 파인튜닝, Phase-Aware 정책 설계, FSM 기반 제어와 실험용 로봇 구성을 정리했다.



<a href="docs/poster/idle-research-poster.pdf">
  <img src="docs/poster/idle-research-poster.png" width="520" alt="자연어 기반 manipulation을 위한 경량 Phase-Aware 로봇 시스템 연구 포스터">
</a>

## 음성에서 구조화된 명령으로

음성 입력은 Whisper Small로 한국어 텍스트로 변환한다. 텍스트 입력은 같은 파서에 바로 전달한다. 팀에서는 Qwen2.5 기반 명령 파서를 파인튜닝해 한국어 지시를 동작, 대상, 목적지, 공간 관계가 담긴 JSON으로 표현하는 언어 모듈을 구성했다. 이 워크스페이스에는 Whisper Small과 4비트 Qwen2.5-3B-Instruct를 사용하는 추론 경로, 명령 정규화 코드, JSON 스키마를 포함한다. [음성·언어 모듈](src/stt/) · [명령 스키마](src/stt/semantic_command_schema.json)

“제일 오른쪽 블록을 바구니에 넣어줘”라는 문장은 `pick_place` 동작, `rightmost` 조건으로 선택할 블록, `basket` 목적지로 표현한다. `rightmost`를 만족하는 블록은 현재 장면에 따라 달라지므로 이 선택을 비전과 관계 모델에 넘긴다. “파란 블록을 바구니에 넣어줘”처럼 색상으로 대상을 지정하면 슬롯의 색상 분류 결과로 바로 선택한다. [명령 실행 오케스트레이터](src/ml/stage4/vision_task_orchestrator.py)

## 작업대 영상과 공간 관계 모델 학습

**Stage 1 · DINOv2 특징 증류.** 작업대 위 고정 카메라로 장면 502개를 수집하고 장면 단위로 학습 351개, 검증 75개, 테스트 76개로 나눴다. HSV로 물체 윤곽을 추출하고 최소 외접 사각형에서 중심과 방향의 의사 라벨을 생성했다. 사전학습된 DINOv2 교사 모델에서 물체 윤곽에 해당하는 패치 특징을 평균 내고, 물체별 특징 벡터를 캐시해 증류에 사용했다. Stage 4에 연결한 구성에서는 ViT-B/14의 768차원 특징을 사용했다. [학습 데이터와 설정](data/TRAINING.md) · [DINO 특징 캐싱](src/ml/stage1/cache_dino.py)

학생 모델은 ResNet18과 DETR 계열 디코더로 영상 한 장을 객체 슬롯으로 표현한다. Hungarian 매칭으로 예측 슬롯과 라벨을 대응시키고, 존재 여부, 정규화된 중심 좌표, 블록의 90° 대칭성을 반영한 yaw 표현 `(cos 4θ, sin 4θ)`, DINO 특징을 함께 학습한다. 추론 시 1280×720 프레임에서 작업 영역을 잘라 416×288로 변환하고, 슬롯이 예측한 위치와 방향을 평면 호모그래피로 로봇 작업 좌표계에 옮긴다. [슬롯 학습 코드](src/ml/stage1/train.py) · [좌표 변환](src/ml/geometry/)

**Stage 2 · 색상 분류.** 슬롯 중심 주변의 64×64 패치를 입력으로 받아 빨강·초록·파랑 블록과 바구니를 구분하도록 ColorNet을 학습했다. 색상 결과는 직접 지정한 물체를 선택하는 데 쓰고, 관계 질의에서는 기준 물체를 식별하는 데 사용한다. [ColorNet 학습 코드](src/ml/stage2/train_color_net.py)

**Stage 4 · 공간 관계 학습.** 작업대 좌표의 기하 규칙으로 여덟 가지 관계에 대한 질의와 정답 객체를 생성했다. 좌우·전후, 최근접·최원거리, 왼쪽 끝·오른쪽 끝이 학습 대상이다. Stage 1과 ColorNet을 고정하고, 관계 종류·기준 물체·작업 단계를 담은 질의 토큰이 객체 슬롯의 특징·색상 확률·좌표·yaw를 교차 어텐션으로 참조하도록 RelationScorer를 학습했다. 모델은 후보별 점수를 내며 정답 슬롯을 기준으로 교차 엔트로피를 계산한다. 동일 작업대의 검증 장면에서 자동 생성한 질의 기준 정확도는 94.2%였다. 이 지표는 참조 물체 선택을 평가하며 음성 인식과 실기 작업 성공률은 별도 평가 항목이다. [관계 라벨 생성](src/ml/stage4/build_labels.py) · [관계 모델 학습](src/ml/stage4/train.py) · [검증 결과](https://github.com/lee-robot-lab/idle_ws/blob/aef01c67388fda842b3c0a935fec2113d186c042/src/ml/README.md#stage-4--relationscorer)

## 물체 선택에서 실기 구동으로

오케스트레이터는 선택한 블록과 목적지의 `(x, y, yaw)`를 `PickPlaceCommand`로 구성해 `/pickplace/command`로 발행한다. 작업 FSM은 접근, 하강, 파지, 상승, 이송, 배치, 후퇴, 홈 복귀를 순서대로 진행한다. 각 단계에서 말단 목표에 대한 역기구학과 충돌 검사를 수행하고 관절 궤적을 계산한다. 제어 노드는 250 Hz에서 궤적을 추종하며 관절 PD 명령과 Pinocchio 기반 중력 보상 토크를 계산한다. CAN 브리지는 1 Mbit/s SocketCAN으로 관절 6축과 그리퍼의 명령 및 피드백을 교환한다. [ROS 2 메시지](src/msgs/msg/PickPlaceCommand.msg) · [계획과 제어](src/phy/) · [CAN 브리지](src/can_interface/)

실기 구성은 고정 카메라와 보정된 작업 평면을 전제로 한다. 영상은 작업 목표를 결정할 때 사용하고, 실행 중에는 관절 피드백으로 궤적을 추종한다. MuJoCo 구성에서는 인식 결과로 장면을 구성하고 같은 작업 명령 경로를 확인할 수 있다. [MuJoCo 실험 구성](docs/sim_natural_language_task_demo.md)

## 실기 데모

작업대 위 블록을 집어 옮기는 로봇 암의 실기 영상이다. 두 영상 모두 2배속으로 재생된다.

| put into basket | stack blocks |
|---|---|
| ![작업대 위 블록을 집어 옮기는 로봇 암, 첫 번째 영상](docs/media/pick-place-0084-motion.gif) | ![작업대 위 블록을 집어 옮기는 로봇 암, 두 번째 영상](docs/media/pick-place-0077.gif) |

## 실행 순서

Ubuntu 22.04와 ROS 2 Humble을 기준으로 한다. 자연어 작업에는 [비전 의존성](src/ml/requirements.txt), [음성·언어 의존성](src/stt/requirements.txt)과 학습 체크포인트가 필요하다. 기본 Stage 4 체크포인트 경로는 `checkpoints/stage4/best.pt`이며 가중치는 저장소에서 제외한다.

1. **빌드한다.** 저장소 루트에서 다음 명령을 실행한다.

   ```bash
   source /opt/ros/humble/setup.bash
   colcon build --symlink-install --packages-select msgs sim idle_common can_interface phy idle_launch
   source install/setup.bash
   ```

2. **카메라와 인식 결과를 확인한다.** `CAMERA_DEVICE=1 bash scripts/real_vision_overlay.sh`로 모델 입력, 객체 오버레이, 장면 JSON을 확인한다. 장치에 맞게 카메라 번호와 작업 평면 보정을 설정한다.
3. **CAN 브리지와 작업 제어를 기동한다.** [실기 체크리스트](BRINGUP_CHECKLIST.md)에 따라 CAN을 설정하고, 워크스페이스 환경을 적용한 별도 터미널에서 브리지와 제어 노드를 실행한다. 모터 전원이 켜진 상태에서 브리지를 시작하면 로봇이 홈 방향으로 움직인다.

   ```bash
   # 터미널 1
   ros2 run can_interface can_bridge_node

   # 터미널 2
   ros2 launch idle_launch pick_place_control.launch.py task_presets_yaml_path:="$PWD/param/tuned/task_presets.yaml"
   ```

4. **작업을 보낸다.** FSM 준비 후 텍스트 또는 음성으로 명령을 입력한다. 좌표를 직접 보내는 제어 검증 절차는 [실기 Pick-and-Place 문서](RUN_PICKPLACE.md)에 정리한다.

   ```bash
   CAMERA_DEVICE=1 bash scripts/real_text_task.sh '제일 오른쪽 블록을 바구니에 넣어줘'
   # 음성으로 실행할 경우
   CAMERA_DEVICE=1 bash scripts/real_voice_task.sh
   ```

## 코드 위치

| 경로 | 내용 |
|---|---|
| [`src/stt`](src/stt/) | 음성 전사, 한국어 명령 파싱, 의미 명령 스키마 |
| [`src/ml`](src/ml/) · [`data/TRAINING.md`](data/TRAINING.md) | 객체 슬롯과 색상·관계 학습, 비전 및 작업 오케스트레이터 |
| [`src/phy`](src/phy/) · [`src/msgs`](src/msgs/) | 작업 FSM, IK, 궤적 실행, 그리퍼 제어, 메시지 |
| [`src/can_interface`](src/can_interface/) · [`motor`](motor/) · [`param`](param/) | 모터 통신, 모니터링, 제어 및 작업 파라미터 |
| [`src/sim`](src/sim/) · [`src/idle_launch`](src/idle_launch/) | 로봇 모델, MuJoCo 및 ROS 2 실행 구성 |

라이선스는 [Apache-2.0](LICENSE)을 따른다.
