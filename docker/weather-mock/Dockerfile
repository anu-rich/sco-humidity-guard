# Weather mock: answers at the Open-Meteo and US National Weather Service API paths with recorded
# responses (server.py, recordings/). Humidity Guard's replay and fixture modes call it over HTTP, so
# the weather reaches IRIS from outside, as with the real services, but with the same numbers every time.
FROM python:3.13-alpine

RUN adduser -D -H -s /sbin/nologin mock
COPY server.py /app/server.py
COPY recordings/ /app/recordings/

USER mock
EXPOSE 8080
CMD ["python", "-u", "/app/server.py"]
