.PHONY: test app run install clean

test:
	chmod +x Scripts/select_sdk.sh Scripts/run_tests.sh
	./Scripts/run_tests.sh

app:
	chmod +x Scripts/select_sdk.sh Scripts/bundle_app.sh
	./Scripts/bundle_app.sh

run: app
	open dist/GeminiSpeak.app

install: app
	rm -rf /Applications/GeminiSpeak.app
	cp -R dist/GeminiSpeak.app /Applications/GeminiSpeak.app
	@echo "Installed to /Applications/GeminiSpeak.app"

clean:
	rm -rf .build .build-native dist
